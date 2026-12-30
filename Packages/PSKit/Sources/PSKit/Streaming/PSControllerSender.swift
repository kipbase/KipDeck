import Foundation

/// Converts controller snapshots into PS5 feedback state and button-history packets.
///
/// Analog sticks and motion travel in the FeedbackState packet; button, trigger, and
/// touchpad changes travel as feedback-history events. The console applies only the
/// newest event of a history packet, so every event is queued as its own packet. Each
/// packet repeats the most recent events for UDP loss tolerance, and the newest packet
/// is retried a few times when nothing supersedes it.
final class PSControllerSender: @unchecked Sendable {
    private static let tailDelays: [TimeInterval] = [0.02, 0.05, 0.10, 0.20]
    private static let historyWindowSize = 8
    private static let pendingHistoryLimit = 64
    private static let stateInterval: TimeInterval = 0.20
    private static let pollInterval: Duration = .milliseconds(8)

    private let transport: PSTakionTransport
    private let lock = NSLock()

    private var currentState = PSControllerState.neutral
    private var orientationTracker = PSMotionOrientationTracker()

    private var nextStateSequence: UInt16 = 1
    private var lastStateSentAt: TimeInterval = 0
    private var stateNeedsSend = false

    private var nextEventSequence: UInt16 = 0
    /// Newest first, capped at `historyWindowSize`.
    private var recentEvents: [Data] = []
    private var pendingHistory: [HistoryPacket] = []
    private var lastHistory: HistoryPacket?
    private var lastHistorySentAt: TimeInterval = 0
    private var historyTailIndex = 0

    private var activeTouchIDs: [UInt8?] = [nil, nil]
    private var nextTouchID: UInt8 = 0

    private var isRunning = false
    private var task: Task<Void, Never>?

    private struct HistoryPacket {
        let sequence: UInt16
        let eventCount: UInt8
        let payload: Data
    }

    private static let orderedButtons: [PSControllerButtons] = [
        .up, .down, .left, .right,
        .cross, .circle, .square, .triangle,
        .l1, .r1,
        .l3, .r3,
        .options, .share,
        .ps, .touchpad,
    ]

    init(transport: PSTakionTransport, initialState: PSControllerState = .neutral) {
        self.transport = transport
        self.currentState = initialState
    }

    func start() {
        lock.lock()
        guard !isRunning else {
            lock.unlock()
            return
        }
        isRunning = true
        lock.unlock()

        let task = Task.detached(priority: .high) { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
        lock.withLock { self.task = task }
    }

    func stop() {
        let task = lock.withLock { () -> Task<Void, Never>? in
            isRunning = false
            let current = task
            task = nil
            return current
        }
        task?.cancel()
    }

    func setState(_ state: PSControllerState) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.withLock {
            var newState = state

            if Self.motionSampleChanged(from: currentState.motion, to: state.motion) {
                let orientation = orientationTracker.update(
                    gyroX: state.motion.gyroX,
                    gyroY: state.motion.gyroY,
                    gyroZ: state.motion.gyroZ,
                    accelX: state.motion.accelX,
                    accelY: state.motion.accelY,
                    accelZ: state.motion.accelZ,
                    at: now
                )
                newState.motion.orientationX = orientation.x
                newState.motion.orientationY = orientation.y
                newState.motion.orientationZ = orientation.z
                newState.motion.orientationW = orientation.w
            } else {
                newState.motion.orientationX = currentState.motion.orientationX
                newState.motion.orientationY = currentState.motion.orientationY
                newState.motion.orientationZ = currentState.motion.orientationZ
                newState.motion.orientationW = currentState.motion.orientationW
            }

            guard newState != currentState else { return }
            let old = currentState
            currentState = newState
            stateNeedsSend = true
            recordHistory(from: old, to: newState)
        }
    }

    // MARK: - Loop

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        var stateToSend: (sequence: UInt16, state: PSControllerState)?
        var historyToSend: HistoryPacket?

        lock.withLock {
            guard isRunning else { return }

            if stateNeedsSend || now - lastStateSentAt >= Self.stateInterval {
                stateToSend = (nextStateSequence, currentState)
                nextStateSequence &+= 1
                lastStateSentAt = now
                stateNeedsSend = false
            }

            if !pendingHistory.isEmpty {
                let queued = pendingHistory.removeFirst()
                historyToSend = queued
                lastHistory = queued
                lastHistorySentAt = now
                historyTailIndex = 0
            } else if let last = lastHistory,
                      historyTailIndex < Self.tailDelays.count,
                      now - lastHistorySentAt >= Self.tailDelays[historyTailIndex] {
                historyToSend = last
                historyTailIndex += 1
            }
        }

        if let stateToSend {
            try? transport.sendFeedbackState(sequence: stateToSend.sequence, state: stateToSend.state)
        }
        if let historyToSend {
            try? transport.sendFeedbackHistory(
                sequence: historyToSend.sequence,
                eventCount: historyToSend.eventCount,
                payload: historyToSend.payload
            )
        }
    }

    // MARK: - History events

    private func recordHistory(from old: PSControllerState, to new: PSControllerState) {
        var events: [Data] = []

        for button in Self.orderedButtons where old.buttons.contains(button) && !new.buttons.contains(button) {
            if let event = Self.buttonEvent(button, pressed: false) {
                events.append(event)
            }
        }

        recordTouchEvents(from: old, to: new, into: &events)

        for button in Self.orderedButtons where !old.buttons.contains(button) && new.buttons.contains(button) {
            if let event = Self.buttonEvent(button, pressed: true) {
                events.append(event)
            }
        }

        let oldL2 = Self.triggerByte(old.leftTrigger)
        let newL2 = Self.triggerByte(new.leftTrigger)
        if oldL2 != newL2 {
            events.append(Data([0x80, 0x86, newL2]))
        }
        let oldR2 = Self.triggerByte(old.rightTrigger)
        let newR2 = Self.triggerByte(new.rightTrigger)
        if oldR2 != newR2 {
            events.append(Data([0x80, 0x87, newR2]))
        }

        guard !events.isEmpty else { return }

        for event in events {
            recentEvents.insert(event, at: 0)
            if recentEvents.count > Self.historyWindowSize {
                recentEvents.removeLast(recentEvents.count - Self.historyWindowSize)
            }
            nextEventSequence &+= 1

            let payload = recentEvents.reduce(into: Data()) { $0.append($1) }
            pendingHistory.append(HistoryPacket(
                sequence: nextEventSequence &- 1,
                eventCount: UInt8(recentEvents.count),
                payload: payload
            ))
        }

        if pendingHistory.count > Self.pendingHistoryLimit {
            pendingHistory.removeFirst(pendingHistory.count - Self.pendingHistoryLimit)
        }
    }

    private func recordTouchEvents(
        from old: PSControllerState,
        to new: PSControllerState,
        into events: inout [Data]
    ) {
        let oldTouches = [old.primaryTouch, old.secondaryTouch]
        let newTouches = [new.primaryTouch, new.secondaryTouch]

        for slot in 0..<2 {
            switch (oldTouches[slot], newTouches[slot]) {
            case let (oldTouch?, nil):
                if let id = activeTouchIDs[slot] {
                    events.append(Self.touchpadEvent(
                        down: false,
                        pointerID: id,
                        x: oldTouch.x,
                        y: oldTouch.y
                    ))
                }
                activeTouchIDs[slot] = nil

            case let (nil, newTouch?):
                let id = allocateTouchID()
                activeTouchIDs[slot] = id
                events.append(Self.touchpadEvent(
                    down: true,
                    pointerID: id,
                    x: newTouch.x,
                    y: newTouch.y
                ))

            case let (oldTouch?, newTouch?):
                if activeTouchIDs[slot] == nil {
                    let id = allocateTouchID()
                    activeTouchIDs[slot] = id
                    events.append(Self.touchpadEvent(
                        down: true,
                        pointerID: id,
                        x: newTouch.x,
                        y: newTouch.y
                    ))
                } else if oldTouch != newTouch, let id = activeTouchIDs[slot] {
                    events.append(Self.touchpadEvent(
                        down: true,
                        pointerID: id,
                        x: newTouch.x,
                        y: newTouch.y
                    ))
                }

            case (nil, nil):
                break
            }
        }
    }

    private func allocateTouchID() -> UInt8 {
        let id = nextTouchID
        nextTouchID = (nextTouchID &+ 1) & 0x7f
        return id
    }

    private static func motionSampleChanged(from old: PSMotionState, to new: PSMotionState) -> Bool {
        old.gyroX != new.gyroX
            || old.gyroY != new.gyroY
            || old.gyroZ != new.gyroZ
            || old.accelX != new.accelX
            || old.accelY != new.accelY
            || old.accelZ != new.accelZ
    }

    static func triggerByte(_ value: Float) -> UInt8 {
        UInt8((max(0, min(1, value)) * 255).rounded())
    }

    /// Touchpad history event: 0xd0 while a finger is down/moving, 0xc0 on release.
    static func touchpadEvent(down: Bool, pointerID: UInt8, x: UInt16, y: UInt16) -> Data {
        let packedX = min(x, 0x0fff)
        let packedY = min(y, 0x0fff)
        return Data([
            down ? 0xd0 : 0xc0,
            pointerID & 0x7f,
            UInt8((packedX >> 4) & 0xff),
            UInt8(((packedX & 0x0f) << 4) | ((packedY >> 8) & 0x0f)),
            UInt8(packedY & 0xff),
        ])
    }

    static func buttonEvent(_ button: PSControllerButtons, pressed: Bool) -> Data? {
        let stateByte: UInt8 = pressed ? 0xff : 0x00

        switch button {
        case .up: return Data([0x80, 0x80, stateByte])
        case .down: return Data([0x80, 0x81, stateByte])
        case .left: return Data([0x80, 0x82, stateByte])
        case .right: return Data([0x80, 0x83, stateByte])
        case .l1: return Data([0x80, 0x84, stateByte])
        case .r1: return Data([0x80, 0x85, stateByte])
        case .cross: return Data([0x80, 0x88, stateByte])
        case .circle: return Data([0x80, 0x89, stateByte])
        case .square: return Data([0x80, 0x8a, stateByte])
        case .triangle: return Data([0x80, 0x8b, stateByte])
        case .l3: return Data([0x80, pressed ? 0xaf : 0x8f])
        case .r3: return Data([0x80, pressed ? 0xb0 : 0x90])
        case .options: return Data([0x80, pressed ? 0xac : 0x8c])
        case .share: return Data([0x80, pressed ? 0xad : 0x8d])
        case .ps: return Data([0x80, pressed ? 0xae : 0x8e])
        case .touchpad: return Data([0x80, pressed ? 0xb1 : 0x91])
        default: return nil
        }
    }
}