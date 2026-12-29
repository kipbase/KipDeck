import Foundation

/// Converts controller snapshots into PS5 feedback state and button-history packets.
///
/// Analog sticks travel in the periodic FeedbackState packet; button presses and releases
/// travel as feedback-history events. Recent events are repeated in every history packet and
/// the newest packet is retried a few times over UDP until another event supersedes it.
final class PSControllerSender: @unchecked Sendable {
    private static let tailDelays: [TimeInterval] = [0.02, 0.05, 0.10, 0.20]
    private static let historyWindowSize = 8
    private static let stateInterval: TimeInterval = 0.20
    private static let pollInterval: Duration = .milliseconds(8)

    private let transport: PSTakionTransport
    private let lock = NSLock()

    private var currentState = PSControllerState.neutral

    private var nextStateSequence: UInt16 = 1
    private var lastStateSentAt: TimeInterval = 0

    private var nextEventSequence: UInt16 = 0
    /// Newest first, capped at `historyWindowSize`.
    private var recentEvents: [Data] = []
    private var queuedHistory: HistoryPacket?
    private var lastHistory: HistoryPacket?
    private var lastHistorySentAt: TimeInterval = 0
    private var historyTailIndex = 0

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
        lock.withLock {
            guard state != currentState else { return }
            let old = currentState
            currentState = state
            recordHistory(from: old, to: state)
        }
    }

    // MARK: - Loop

    private func tick() {
        let now = Date().timeIntervalSinceReferenceDate
        var stateToSend: (sequence: UInt16, state: PSControllerState)?
        var historyToSend: HistoryPacket?

        lock.withLock {
            guard isRunning else { return }

            if now - lastStateSentAt >= Self.stateInterval {
                stateToSend = (nextStateSequence, currentState)
                nextStateSequence &+= 1
                lastStateSentAt = now
            }

            if let queued = queuedHistory {
                historyToSend = queued
                lastHistory = queued
                lastHistorySentAt = now
                historyTailIndex = 0
                queuedHistory = nil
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
            nextEventSequence &+= 1
        }
        if recentEvents.count > Self.historyWindowSize {
            recentEvents.removeLast(recentEvents.count - Self.historyWindowSize)
        }

        let payload = recentEvents.reduce(into: Data()) { $0.append($1) }
        queuedHistory = HistoryPacket(
            sequence: nextEventSequence &- 1,
            eventCount: UInt8(recentEvents.count),
            payload: payload
        )
    }

    static func triggerByte(_ value: Float) -> UInt8 {
        UInt8((max(0, min(1, value)) * 255).rounded())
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
