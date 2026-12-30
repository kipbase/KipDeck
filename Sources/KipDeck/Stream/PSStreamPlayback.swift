import AppKit
import CoreVideo
import Foundation
import Network
import Observation
import PSKit
import QuartzCore
import StreamKit

private final class PSRendererVideoSink: PSVideoFrameSink, @unchecked Sendable {
    private struct PendingFrame {
        let pixelBuffer: CVPixelBuffer
        let rtpTimestamp: UInt32
        let due: CFTimeInterval
    }

    private let renderer: StreamRenderer
    private let audioPlayer: PSAudioPlayer
    private let queue = DispatchQueue(label: "com.kipbase.KipDeck.ps-video-sync", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: [PendingFrame] = []
    private var isDrainScheduled = false
    private var lastRawFrameIndex: UInt16?
    private var unwrappedFrameIndex: UInt64 = 0
    private var generation: UInt64 = 0
    private static let maximumPendingFrames = 20
    private static let rtpTicksPerFrame: UInt64 = 1_500 // 90 kHz / 60 Hz

    init(renderer: StreamRenderer, audioPlayer: PSAudioPlayer) {
        self.renderer = renderer
        self.audioPlayer = audioPlayer
    }

    /// Drops buffered frames and invalidates scheduled drain callbacks when a
    /// session is torn down for a reconnect.
    func flush() {
        lock.lock()
        generation &+= 1
        pending.removeAll()
        isDrainScheduled = false
        lastRawFrameIndex = nil
        unwrappedFrameIndex = 0
        lock.unlock()
    }

    func receive(_ frame: PSVideoFrame) {
        let now = CACurrentMediaTime()
        let delay = audioPlayer.videoSyncDelay()
        let rawFrameIndex = UInt16(truncatingIfNeeded: frame.presentationTime.value)
        let pixelBuffer = frame.pixelBuffer

        lock.lock()
        if let lastRawFrameIndex {
            let delta = rawFrameIndex &- lastRawFrameIndex
            if delta > 0 && delta < 0x8000 {
                unwrappedFrameIndex &+= UInt64(delta)
            }
        } else {
            unwrappedFrameIndex = UInt64(rawFrameIndex)
        }
        lastRawFrameIndex = rawFrameIndex
        // PSVideoReceiver stamps frames on a 60 Hz counter; StreamKit's frame
        // pacer and frame-generation cadence both expect 90 kHz RTP ticks.
        let rtpTimestamp = UInt32(truncatingIfNeeded: unwrappedFrameIndex &* Self.rtpTicksPerFrame)
        var due = now + delay
        if let last = pending.last {
            due = max(due, last.due + 0.001)
        }
        pending.append(PendingFrame(pixelBuffer: pixelBuffer, rtpTimestamp: rtpTimestamp, due: due))
        if pending.count > Self.maximumPendingFrames {
            pending.removeFirst(pending.count - Self.maximumPendingFrames)
        }
        let shouldSchedule = !isDrainScheduled
        if shouldSchedule {
            isDrainScheduled = true
        }
        let expectedGeneration = generation
        lock.unlock()

        if shouldSchedule {
            scheduleNext(generation: expectedGeneration)
        }
    }

    private func scheduleNext(generation expectedGeneration: UInt64) {
        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            return
        }
        guard let first = pending.first else {
            isDrainScheduled = false
            lock.unlock()
            return
        }
        let wait = max(0, first.due - CACurrentMediaTime())
        lock.unlock()
        queue.asyncAfter(deadline: .now() + wait) { [weak self] in
            self?.drainReady(generation: expectedGeneration)
        }
    }

    private func drainReady(generation expectedGeneration: UInt64) {
        let now = CACurrentMediaTime()
        var ready: [PendingFrame] = []
        lock.lock()
        guard generation == expectedGeneration else {
            lock.unlock()
            return
        }
        while let first = pending.first, first.due <= now + 0.0005 {
            ready.append(first)
            pending.removeFirst()
        }
        let hasMore = !pending.isEmpty
        if !hasMore {
            isDrainScheduled = false
        }
        lock.unlock()

        for item in ready {
            renderer.render(
                item.pixelBuffer,
                timing: DecodedFrameTiming(
                    rtpTimestamp: item.rtpTimestamp,
                    arrival: CACurrentMediaTime()
                )
            )
        }
        if hasMore {
            scheduleNext(generation: expectedGeneration)
        }
    }
}

/// Converts PS5 haptics PCM frames into left/right rumble intensities.
/// Haptic frames are stereo interleaved little-endian Int16 samples; energy is
/// accumulated over ~40 ms so controller updates stay smooth and inexpensive.
private final class PSHapticsRumbleProcessor: PSHapticsFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private let onRumble: @Sendable (Float, Float) -> Void
    private let onRawHaptics: @Sendable (Data) -> Bool
    private var sumLeft = 0.0
    private var sumRight = 0.0
    private var pairCount = 0
    private var lastEmitTime: CFTimeInterval = 0

    init(
        onRumble: @escaping @Sendable (Float, Float) -> Void,
        onRawHaptics: @escaping @Sendable (Data) -> Bool = { _ in false }
    ) {
        self.onRumble = onRumble
        self.onRawHaptics = onRawHaptics
    }

    func receive(_ frame: PSHapticsFrame) {
        // Prefer raw DualSense haptics PCM when the wired controller's USB audio
        // interface is available; otherwise fall back to motor rumble.
        if onRawHaptics(frame.data) {
            lock.withLock {
                sumLeft = 0
                sumRight = 0
                pairCount = 0
            }
            return
        }
        let byteCount = frame.data.count
        let pairs = byteCount / 4
        guard pairs > 0 else { return }

        var frameLeft = 0.0
        var frameRight = 0.0
        frame.data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in 0..<pairs {
                let offset = index * 4
                let left = Int16(bitPattern: UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8))
                let right = Int16(bitPattern: UInt16(bytes[offset + 2]) | (UInt16(bytes[offset + 3]) << 8))
                frameLeft += Double(abs(Int(left)))
                frameRight += Double(abs(Int(right)))
            }
        }

        let now = CACurrentMediaTime()
        lock.lock()
        sumLeft += frameLeft
        sumRight += frameRight
        pairCount += pairs
        guard pairCount > 0, now - lastEmitTime >= 0.04 else {
            lock.unlock()
            return
        }
        let averageLeft = sumLeft / Double(pairCount)
        let averageRight = sumRight / Double(pairCount)
        sumLeft = 0
        sumRight = 0
        pairCount = 0
        lastEmitTime = now
        lock.unlock()

        onRumble(Self.intensity(for: averageLeft), Self.intensity(for: averageRight))
    }

    private static func intensity(for averageAbsolute: Double) -> Float {
        // Matches Chiaki's haptics-to-rumble scale (mean |sample| * 2 / 65535),
        // with a gentle boost so small DualSense haptic ticks are still felt.
        let raw = averageAbsolute / 32767.5
        guard raw > 0.006 else { return 0 }
        return Float(min(1, max(0.08, pow(raw, 0.75) * 1.5)))
    }
}

private final class PSStreamSessionSlot: @unchecked Sendable {
    private let lock = NSLock()
    private var session: PSStreamSession?

    func replace(_ newSession: PSStreamSession?) -> PSStreamSession? {
        lock.withLock {
            let old = session
            session = newSession
            return old
        }
    }

    func current() -> PSStreamSession? {
        lock.withLock { session }
    }

    func send(_ state: PSControllerState) {
        current()?.send(state)
    }
}

enum PSStreamRecoveryState: Equatable {
    case reconnecting(attempt: Int, total: Int)
    case failed(message: String, canRetry: Bool)
}

@MainActor
@Observable
final class PSStreamPlayback {
    let console: PSConsole
    let renderer: StreamRenderer
    let videoCodec: PSVideoCodec

    private(set) var phase: PSStreamPhase = .connecting
    private(set) var setupStage: PSStreamSetupStage = .preparingSession
    private(set) var hasFirstFrame = false
    private(set) var statistics = PSStreamStatistics()
    private(set) var generatedFramesPerSecond: Double?
    private(set) var displayLatencyMs: Double?
    private(set) var recoveryState: PSStreamRecoveryState?

    @ObservationIgnored private let connectInfo: PSStreamConnectInfo
    @ObservationIgnored private let hapticsProcessor: PSHapticsRumbleProcessor
    @ObservationIgnored private let audioPlayer = PSAudioPlayer()
    @ObservationIgnored private let sessionSlot = PSStreamSessionSlot()
    @ObservationIgnored private let onTriggerEffects: @Sendable (PSTriggerEffects) -> Void
    @ObservationIgnored private let onEnd: (String?) -> Void
    @ObservationIgnored private var currentVideoSink: PSRendererVideoSink?
    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var lifecycleTask: Task<Void, Never>?
    @ObservationIgnored private var autoReconnectAttemptsUsed = 0
    @ObservationIgnored private var startupReconnectAttemptsUsed = 0
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var isObservingLifecycle = false
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let pathMonitorQueue = DispatchQueue(label: "com.kipbase.KipDeck.ps-network-path")
    @ObservationIgnored private var lastPathSignature: String?
    @ObservationIgnored private var streamingPathSignature: String?
    @ObservationIgnored private var isHDRDisplayAvailable = HDRDisplaySupport.anyScreenSupportsHDR

    private static let maxAutoReconnectAttempts = 2
    private static let maxStartupReconnectAttempts = 3
    private static let frameStallTimeout: TimeInterval = 5
    private static let firstFrameTimeout: TimeInterval = 15
    private static let reconnectDelays: [TimeInterval] = [1, 3]
    private static let startupReconnectDelays: [TimeInterval] = [1, 2, 3]

    var modelName: String {
        switch console.model {
        case .playStation5: "PlayStation 5"
        case .playStation4: "PlayStation 4"
        case .playStation4Pro: "PlayStation 4 Pro"
        }
    }

    init(
        console: PSConsole,
        renderer: StreamRenderer,
        quality: ConsoleQualityOption = .automatic,
        videoCodec: PSVideoCodec = .h264,
        maxBitrateKbps: UInt32 = 30_000,
        volume: Float = 1,
        audioOutputDeviceUID: String? = nil,
        onRumble: @escaping @Sendable (Float, Float) -> Void = { _, _ in },
        onRawHaptics: @escaping @Sendable (Data) -> Bool = { _ in false },
        onTriggerEffects: @escaping @Sendable (PSTriggerEffects) -> Void = { _ in },
        onEnd: @escaping (String?) -> Void
    ) throws {
        self.console = console
        self.renderer = renderer
        self.videoCodec = videoCodec
        self.onTriggerEffects = onTriggerEffects
        self.onEnd = onEnd
        self.connectInfo = try PSStreamConnectInfo(
            console: console,
            resolution: quality.playStationStreamResolution,
            videoCodec: videoCodec,
            maxBitrateKbps: maxBitrateKbps
        )
        self.hapticsProcessor = PSHapticsRumbleProcessor(
            onRumble: onRumble,
            onRawHaptics: onRawHaptics
        )
        audioPlayer.setVolume(volume)
        audioPlayer.setOutputDevice(uid: audioOutputDeviceUID)
        renderer.notifyFirstFrame { [weak self] in
            Task { @MainActor in
                self?.hasFirstFrame = true
            }
        }
    }

    func start() {
        guard !isStopping, sessionSlot.current() == nil, recoveryState == nil else { return }
        startLifecycleObservers()
        connectSession()
    }

    private func connectSession() {
        guard !isStopping else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        monitorTask?.cancel()
        monitorTask = nil

        let session = PSStreamSession(connectInfo: connectInfo)
        let sink = PSRendererVideoSink(renderer: renderer, audioPlayer: audioPlayer)
        currentVideoSink = sink
        session.setVideoSink(sink)
        session.setHapticsSink(hapticsProcessor)
        session.setTriggerEffectsHandler(onTriggerEffects)
        session.setAudioSink(audioPlayer)
        if let previous = sessionSlot.replace(session) {
            Task { await previous.stop() }
        }
        audioPlayer.start()
        phase = .connecting
        setupStage = .preparingSession
        monitorTask = Task { [weak self, weak session] in
            guard let self, let session else { return }
            await self.monitor(session: session)
        }
    }

    private func monitor(session: PSStreamSession) async {
        do {
            try await session.start()
        } catch {
            guard !Task.isCancelled else { return }
            let mapped = (error as? PSStreamError) ?? .connectionFailed(error.localizedDescription)
            handleSessionFailure(mapped, from: session)
            return
        }
        guard !Task.isCancelled, sessionSlot.current() === session else { return }
        phase = .waitingForFirstFrame
        setupStage = session.setupStage
        let waitingSince = Date().timeIntervalSinceReferenceDate
        var wasStreaming = false

        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { break }
            guard sessionSlot.current() === session else { return }
            updateStats(from: session)
            let current = session.phase
            if phase != current { phase = current }
            let stage = session.setupStage
            if setupStage != stage { setupStage = stage }

            if current == .streaming {
                if !wasStreaming {
                    wasStreaming = true
                    streamingPathSignature = lastPathSignature
                }
                if !hasFirstFrame { hasFirstFrame = true }
                if autoReconnectAttemptsUsed != 0 { autoReconnectAttemptsUsed = 0 }
                if startupReconnectAttemptsUsed != 0 { startupReconnectAttemptsUsed = 0 }
                if recoveryState != nil { recoveryState = nil }
            } else {
                wasStreaming = false
                if current == .waitingForFirstFrame,
                   Date().timeIntervalSinceReferenceDate - waitingSince > Self.firstFrameTimeout {
                    handleSessionFailure(.connectionFailed("等待 PlayStation 画面超时。"), from: session)
                    return
                }
            }

            if case .failed(let error) = current {
                handleSessionFailure(error, from: session)
                return
            }
            if let lastFrame = session.mostRecentFrameTime,
               Date().timeIntervalSinceReferenceDate - lastFrame > Self.frameStallTimeout {
                handleSessionFailure(.connectionFailed("PlayStation 串流画面已中断。"), from: session)
                return
            }
        }
    }

    private func updateStats(from session: PSStreamSession) {
        var currentStatistics = session.statistics
        currentStatistics.audioLatencyMs = audioPlayer.audioLatencyMs
        if currentStatistics != statistics {
            statistics = currentStatistics
        }
        let currentGenerated = renderer.generatedFramesPerSecond
        if currentGenerated != generatedFramesPerSecond {
            generatedFramesPerSecond = currentGenerated
        }
        let currentDisplayLatency = renderer.displayLatencyMs
        if currentDisplayLatency != displayLatencyMs {
            displayLatencyMs = currentDisplayLatency
        }
    }

    private func handleSessionFailure(_ error: PSStreamError, from session: PSStreamSession?) {
        guard !isStopping else { return }
        if let session, sessionSlot.current() !== session { return }

        let message = Self.message(for: error)
        let retryable = Self.isRetryable(error)
        if let failedSession = tearDownCurrentSession() {
            Task { await failedSession.stop() }
        }

        if retryable && !hasFirstFrame,
           Self.isStartupRetryable(error, stage: session?.setupStage ?? .preparingSession),
           startupReconnectAttemptsUsed < Self.maxStartupReconnectAttempts {
            startupReconnectAttemptsUsed += 1
            let attempt = startupReconnectAttemptsUsed
            DiagnosticLog.log("playstation startup reconnect attempt \(attempt)/\(Self.maxStartupReconnectAttempts): \(error)")
            phase = .connecting
            setupStage = .preparingSession
            // Keep recoveryState nil so the connecting overlay stays visible
            // while the console finishes waking from Rest Mode.
            recoveryState = nil
            scheduleReconnect(after: Self.startupReconnectDelay(for: attempt))
        } else if retryable && hasFirstFrame && autoReconnectAttemptsUsed < Self.maxAutoReconnectAttempts {
            autoReconnectAttemptsUsed += 1
            let attempt = autoReconnectAttemptsUsed
            recoveryState = .reconnecting(attempt: attempt, total: Self.maxAutoReconnectAttempts)
            phase = .connecting
            setupStage = .preparingSession
            scheduleReconnect(after: Self.reconnectDelay(for: attempt))
        } else {
            phase = .failed(error)
            recoveryState = .failed(message: message, canRetry: retryable)
        }
    }

    private func scheduleReconnect(after delay: TimeInterval) {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            await self.proceedWithReconnect()
        }
    }

    private func proceedWithReconnect() async {
        guard !isStopping else { return }
        reconnectTask = nil
        let host = connectInfo.host
        let reachable = await Task.detached(priority: .utility) {
            PSStreamProbe.isStreamingPortOpen(host: host, timeoutMilliseconds: 800)
        }.value
        guard !isStopping else { return }
        if reachable {
            connectSession()
        } else {
            handleSessionFailure(.connectionFailed("PlayStation 主机当前不可达。"), from: nil)
        }
    }

    /// Manual retry from the failure overlay. Auto-reconnect only reuses the
    /// existing retry budget when a stream was already flowing.
    func retry() {
        guard !isStopping, recoveryState != nil, sessionSlot.current() == nil else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        autoReconnectAttemptsUsed = 0
        startupReconnectAttemptsUsed = 0
        recoveryState = .reconnecting(attempt: 0, total: Self.maxAutoReconnectAttempts)
        phase = .connecting
        setupStage = .preparingSession
        connectSession()
    }

    @discardableResult
    private func tearDownCurrentSession() -> PSStreamSession? {
        monitorTask?.cancel()
        monitorTask = nil
        currentVideoSink?.flush()
        currentVideoSink = nil
        audioPlayer.stop()
        onTriggerEffects(.off)
        return sessionSlot.replace(nil)
    }

    private func startLifecycleObservers() {
        guard !isObservingLifecycle else { return }
        isObservingLifecycle = true
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemDidWake()
            }
        }
        pathMonitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let signature = Self.pathSignature(for: path)
            Task { @MainActor [weak self] in
                self?.handleNetworkPathUpdate(signature: signature, satisfied: satisfied)
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)
    }

    private func stopLifecycleObservers() {
        guard isObservingLifecycle else { return }
        isObservingLifecycle = false
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        pathMonitor.cancel()
    }

    nonisolated private static func pathSignature(for path: NWPath) -> String {
        guard path.status == .satisfied else { return "offline" }
        var parts: [String] = []
        if path.usesInterfaceType(.wifi) { parts.append("wifi") }
        if path.usesInterfaceType(.wiredEthernet) { parts.append("wired") }
        if path.usesInterfaceType(.cellular) { parts.append("cellular") }
        if path.usesInterfaceType(.loopback) { parts.append("loopback") }
        if path.usesInterfaceType(.other) { parts.append("other") }
        if parts.isEmpty { parts.append("online") }
        return parts.joined(separator: "+")
    }

    private func handleNetworkPathUpdate(signature: String, satisfied: Bool) {
        guard let previous = lastPathSignature else {
            lastPathSignature = signature
            return
        }
        guard signature != previous else { return }
        lastPathSignature = signature
        guard !isStopping, hasFirstFrame, recoveryState == nil else { return }
        if satisfied, signature == streamingPathSignature {
            lifecycleTask?.cancel()
            lifecycleTask = nil
            return
        }
        scheduleLifecycleReconnect(after: satisfied ? 0.8 : 0.4)
    }

    private func scheduleLifecycleReconnect(after delay: TimeInterval) {
        lifecycleTask?.cancel()
        lifecycleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            guard self.recoveryState == nil, !self.isStopping else { return }
            if self.lastPathSignature == self.streamingPathSignature { return }
            self.beginLifecycleReconnect()
        }
    }

    private func handleSystemDidWake() {
        guard !isStopping, hasFirstFrame, recoveryState == nil else { return }
        lifecycleTask?.cancel()
        lifecycleTask = nil
        beginLifecycleReconnect()
    }

    private func beginLifecycleReconnect() {
        guard !isStopping, recoveryState == nil, hasFirstFrame else { return }
        if let session = tearDownCurrentSession() {
            Task { await session.stop() }
        }
        streamingPathSignature = nil
        autoReconnectAttemptsUsed = 1
        recoveryState = .reconnecting(attempt: 1, total: Self.maxAutoReconnectAttempts)
        phase = .connecting
        setupStage = .preparingSession
        scheduleReconnect(after: 1.0)
    }

    /// Entry point used by `ControllerHub.gamepadRouter`; safe to call from the input queue.
    nonisolated func receiveGamepad(slot: UInt8, state: GamepadState?) {
        guard slot == 0 else { return }
        sessionSlot.send(state?.psControllerState() ?? .neutral)
    }

    func setVolume(_ volume: Double) {
        audioPlayer.setVolume(Float(volume))
    }

    func setAudioOutputDevice(uid: String?) {
        audioPlayer.setOutputDevice(uid: uid)
    }

    func setHDRDisplayAvailable(_ available: Bool, using settings: SettingsStore) {
        isHDRDisplayAvailable = available
        applyEnhancements(from: settings)
    }

    func applyEnhancements(from settings: SettingsStore) {
        // SDR-to-HDR tone mapping is only valid for the H.264 SDR stream.
        // H.265 HDR frames already carry native HDR and must pass through.
        let isToneMappingHDR =
            videoCodec == .h264
            && settings.playStationHDRToneMappingEnabled
            && isHDRDisplayAvailable
        renderer.setEnhancements(
            RenderEnhancements(
                isUpscaling: settings.metalFXUpscalingEnabled,
                sharpening: Float(settings.sharpening),
                fit: .fit,
                isToneMappingHDR: isToneMappingHDR
            )
        )
        let frameGenerationEnabled = settings.frameGenerationEnabled && FrameGenerationSupport.isSupported
        renderer.setFrameGenerationEnabled(
            forThirtyFPSGames: frameGenerationEnabled,
            forSixtyFPSGames: frameGenerationEnabled
        )
    }

    func disconnect(powerOffConsole: Bool = false) {
        guard !isStopping else { return }
        isStopping = true
        reconnectTask?.cancel()
        reconnectTask = nil
        lifecycleTask?.cancel()
        lifecycleTask = nil
        stopLifecycleObservers()
        let session = tearDownCurrentSession()
        Task { [weak self] in
            if let session {
                if powerOffConsole {
                    // Like Chiaki's stopSession(sleep): ask the console to enter Rest Mode
                    // on the still-open control channel before closing the session sockets.
                    let sent = await session.goToBed()
                    if sent {
                        try? await Task.sleep(for: .milliseconds(200))
                    }
                }
                await session.stop()
            }
            await MainActor.run {
                self?.onEnd(nil)
            }
        }
    }

    private static func reconnectDelay(for attempt: Int) -> TimeInterval {
        let index = max(0, min(attempt - 1, reconnectDelays.count - 1))
        return reconnectDelays[index]
    }

    private static func startupReconnectDelay(for attempt: Int) -> TimeInterval {
        let index = max(0, min(attempt - 1, startupReconnectDelays.count - 1))
        return startupReconnectDelays[index]
    }

    /// A console waking from Rest Mode opens TCP 9295 before Remote Play is
    /// fully ready, which closes the control channel once. Retry early setup
    /// failures, but not first-frame timeouts (those already cost 15 seconds).
    private static func isStartupRetryable(_ error: PSStreamError, stage: PSStreamSetupStage) -> Bool {
        guard case .connectionFailed = error else { return false }
        switch stage {
        case .preparingSession, .controlChannel, .takionHandshake, .streamSetup:
            return true
        case .waitingForFirstFrame, .streaming:
            return false
        }
    }

    private static func isRetryable(_ error: PSStreamError) -> Bool {
        switch error {
        case .remotePlayEnded, .notRegistered, .authenticationRequired, .cancelled, .notImplemented:
            return false
        case .connectionFailed, .protocolViolation:
            return true
        }
    }

    private static func message(for error: PSStreamError) -> String {
        switch error {
        case .remotePlayEnded:
            return "主机端已结束远程游玩。"
        case .notRegistered:
            return "请先配对 PlayStation 主机。"
        case .authenticationRequired:
            return "登录已过期，请重新登录。"
        case .connectionFailed(let message):
            return message
        case .protocolViolation:
            return "PlayStation 串流连接失败。"
        case .notImplemented(let feature):
            return feature
        case .cancelled:
            return "连接已取消。"
        }
    }
}

private extension ConsoleQualityOption {
    var playStationStreamResolution: PSStreamResolution {
        switch self {
        case .p720: .r720p
        case .p1080, .p1440, .automatic: .r1080p
        }
    }
}
