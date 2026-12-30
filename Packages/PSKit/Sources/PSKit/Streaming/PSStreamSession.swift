import CoreVideo
import Darwin
import Foundation

/// Connection parameters for a PlayStation Remote Play stream.
public struct PSStreamConnectInfo: Hashable, Sendable {
    public let console: PSConsole
    public let registeredHost: PSRegisteredHost
    public let host: String
    public let port: UInt16
    public let resolution: PSStreamResolution
    public let videoCodec: PSVideoCodec
    public let maxBitrateKbps: UInt32

    public init(
        console: PSConsole,
        port: UInt16 = 9295,
        resolution: PSStreamResolution = .r1080p,
        videoCodec: PSVideoCodec = .h264,
        maxBitrateKbps: UInt32 = 15_000
    ) throws {
        guard let host = console.hostAddress?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty else {
            throw PSStreamError.connectionFailed("The console address is missing.")
        }
        guard let registered = console.registeredHost else {
            throw PSStreamError.notRegistered
        }
        self.console = console
        self.registeredHost = registered
        self.host = host
        self.port = port
        self.resolution = resolution
        self.videoCodec = videoCodec
        self.maxBitrateKbps = maxBitrateKbps
    }
}

/// Minimal PS5 Remote Play session initiation (`/sie/ps5/rp/sess/init`).
///
/// This is the first real network exchange of a PlayStation stream: the console
/// answers with an `RP-Nonce` which seeds the authenticated control channel.
enum PSSessionInitiation {
    struct Response: Sendable {
        let statusCode: Int
        let nonce: Data
        let serverType: UInt32?
        let headers: [String: String]
    }

    static let pathPS5 = "/sie/ps5/rp/sess/init"
    static let rpVersionPS5 = "1.0"

    static func requestHeader(hostHeader: String, registrationKey: Data, rpVersion: String = rpVersionPS5) -> Data {
        let trimmedKey = trimmedRegistrationKey(registrationKey)
        let keyHex = trimmedKey.map { String(format: "%02x", $0) }.joined()
        let header = "GET \(pathPS5) HTTP/1.1\r\n"
            + "Host: \(hostHeader)\r\n"
            + "User-Agent: remoteplay Windows\r\n"
            + "Connection: close\r\n"
            + "Content-Length: 0\r\n"
            + "RP-Registkey: \(keyHex)\r\n"
            + "Rp-Version: \(rpVersion)\r\n"
            + "\r\n"
        return Data(header.utf8)
    }

    static func trimmedRegistrationKey(_ key: Data) -> Data {
        if let zero = key.firstIndex(of: 0) {
            return key[..<zero]
        }
        return key
    }

    static func request(
        host: String,
        port: UInt16,
        registrationKey: Data,
        timeoutMilliseconds: Int
    ) throws -> Response {
        let addresses = try PSSocket.resolve(host: host, port: port, sockType: SOCK_STREAM)
        guard !addresses.isEmpty else {
            throw PSStreamError.connectionFailed("The console address could not be resolved.")
        }

        var lastError: Error = PSStreamError.connectionFailed("No usable address.")
        for address in addresses {
            var fd: Int32 = -1
            do {
                fd = try PSSocket.connectTCP(address: address, timeoutMilliseconds: timeoutMilliseconds)
                let request = requestHeader(hostHeader: "\(host):\(port)", registrationKey: registrationKey)
                try PSSocket.sendAll(fd, data: request, timeoutMilliseconds: timeoutMilliseconds)

                let delimiter = Data("\r\n\r\n".utf8)
                let (headerData, _) = try PSSocket.receive(
                    until: delimiter,
                    fd: fd,
                    maxBytes: 16 * 1024,
                    timeoutMilliseconds: timeoutMilliseconds
                )
                guard let parsed = PSRegistrationProtocol.parseHTTPResponseHead(headerData) else {
                    throw PSStreamError.protocolViolation("The console returned an invalid session response header.")
                }
                let nonce = try parseNonce(headers: parsed.headers, statusCode: parsed.statusCode)
                PSDebugLog.log("session init response status=\(parsed.statusCode) headers=\(parsed.headers) request=\(String(data: request, encoding: .utf8) ?? "")")
                let serverType = parseServerType(headers: parsed.headers)
                Darwin.close(fd)
                return Response(
                    statusCode: parsed.statusCode,
                    nonce: nonce,
                    serverType: serverType,
                    headers: parsed.headers
                )
            } catch {
                if fd >= 0 {
                    Darwin.close(fd)
                }
                lastError = error
            }
        }
        throw lastError
    }

    private static func parseNonce(headers: [String: String], statusCode: Int) throws -> Data {
        guard statusCode == 200 else {
            let reason = headers["rp-application-reason"].map(describeReason) ?? "unknown reason"
            throw PSStreamError.connectionFailed("The console rejected the session request (HTTP \(statusCode), \(reason)).")
        }
        guard let nonceValue = headers["rp-nonce"], let decoded = Data(base64Encoded: nonceValue) else {
            throw PSStreamError.protocolViolation("The session response is missing a valid RP-Nonce.")
        }
        guard decoded.count == 16 else {
            throw PSStreamError.protocolViolation("The session nonce has an unexpected length (\(decoded.count) bytes).")
        }
        return decoded
    }

    private static func parseServerType(headers: [String: String]) -> UInt32? {
        guard let value = headers["rp-server-type"] else { return nil }
        if value.hasPrefix("0x") || value.hasPrefix("0X") {
            return UInt32(value.dropFirst(2), radix: 16)
        }
        return UInt32(value, radix: 16) ?? UInt32(value)
    }

    static func describeReason(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespaces)
        let parsed: UInt32?
        if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
            parsed = UInt32(trimmed.dropFirst(2), radix: 16)
        } else if let decimal = UInt32(trimmed) {
            parsed = decimal
        } else {
            parsed = UInt32(trimmed, radix: 16)
        }
        switch parsed {
        case 0x80108B09: return "registration failed"
        case 0x80108B02: return "invalid PSN account ID"
        case 0x80108B10: return "Remote Play is already in use"
        case 0x80108B15: return "Remote Play on the console crashed"
        case 0x80108B11: return "RP-Version mismatch"
        case 0x80108BFF: return "unknown application error"
        default: return "error \(rawValue)"
        }
    }
}

/// PlayStation Remote Play session.
///
/// The transport is built in stages; session initiation is live, while the
/// authenticated control channel and Takion video transport are still being
/// integrated.
public final class PSStreamSession: PSStreamSessionControlling, PSVideoFrameSink, PSAudioFrameSink, @unchecked Sendable {
    public let sessionID = UUID()
    public let connectInfo: PSStreamConnectInfo

    private let lock = NSLock()
    private var _phase: PSStreamPhase = .idle
    private var _setupStage: PSStreamSetupStage = .preparingSession
    private var _statistics: PSStreamStatistics
    private var videoSink: (any PSVideoFrameSink)?
    private var audioSink: (any PSAudioFrameSink)?
    private var hapticsSink: (any PSHapticsFrameSink)?
    private var triggerEffectsHandler: (@Sendable (PSTriggerEffects) -> Void)?
    private var sessionNonce: Data?
    private var handshakeKey: Data?
    private var controlChannel: PSControlChannel?
    private var takionTransport: PSTakionTransport?
    private var receiverTask: Task<Void, Never>?
    private var feedbackTask: Task<Void, Never>?
    private var controlTask: Task<Void, Never>?
    private var controllerSender: PSControllerSender?
    private var hapticsReceiver: PSHapticsReceiver?
    private var audioReceiver: PSAudioReceiver?
    private var pendingControllerState = PSControllerState.neutral
    private var videoReceiver: PSVideoReceiver?
    private let packetStats = PSPacketStats()
    private let decodeStats = PSDecodeStats()
    private var lossWindowReceived: UInt64 = 0
    private var lossWindowLost: UInt64 = 0
    private var lossWindowStart = Date().timeIntervalSinceReferenceDate
    private var lastFrameTime: TimeInterval?
    private var frameWindowCount = 0
    private var frameWindowStart = Date().timeIntervalSinceReferenceDate
    private var videoByteWindowCount = 0
    private var videoByteWindowStart = Date().timeIntervalSinceReferenceDate
    private var audioByteWindowCount = 0
    private var audioByteWindowStart = Date().timeIntervalSinceReferenceDate

    public var phase: PSStreamPhase {
        lock.withLock { _phase }
    }

    public var setupStage: PSStreamSetupStage {
        lock.withLock { _setupStage }
    }

    public var statistics: PSStreamStatistics {
        lock.withLock { _statistics }
    }

    public var mostRecentFrameTime: TimeInterval? {
        lock.withLock { lastFrameTime }
    }

    public init(connectInfo: PSStreamConnectInfo) {
        self.connectInfo = connectInfo
        self._statistics = PSStreamStatistics(codec: connectInfo.videoCodec.displayName)
    }

    public convenience init(
        console: PSConsole,
        port: UInt16 = 9295,
        resolution: PSStreamResolution = .r1080p,
        videoCodec: PSVideoCodec = .h264,
        maxBitrateKbps: UInt32 = 15_000
    ) throws {
        self.init(connectInfo: try PSStreamConnectInfo(
            console: console,
            port: port,
            resolution: resolution,
            videoCodec: videoCodec,
            maxBitrateKbps: maxBitrateKbps
        ))
    }

    public func start() async throws {
        guard lock.withLock({ _phase.isTerminal || _phase == .idle }) else {
            return
        }
        setPhase(.connecting)
        setSetupStage(.preparingSession)

        do {
            try Task.checkCancellation()
            let timeoutMilliseconds = 5_000
            let response = try await withStage("会话初始化") {
                try await Task.detached(priority: .userInitiated) { [connectInfo] in
                    try PSSessionInitiation.request(
                        host: connectInfo.host,
                        port: connectInfo.port,
                        registrationKey: connectInfo.registeredHost.registrationKey,
                        timeoutMilliseconds: timeoutMilliseconds
                    )
                }.value
            }

            try Task.checkCancellation()
            sessionNonce = response.nonce
            setPhase(.handshaking)
            setSetupStage(.controlChannel)

            let channel = try await withStage("控制通道连接") {
                try await Task.detached(priority: .userInitiated) { [connectInfo, nonce = response.nonce] in
                    try PSControlChannel.connect(connectInfo: connectInfo, nonce: nonce)
                }.value
            }
            try Task.checkCancellation()
            lock.withLock { controlChannel = channel }
            setPhase(.negotiating)
            // Local LAN Remote Play (manual IP / local pairing) does not use PSN RUDP.
            // Like Chiaki, do not block waiting for 0x34 here: on LAN the console
            // proceeds directly to the Takion UDP stream after the control channel.
            setSetupStage(.takionHandshake)
            let transport = try await withStage("Takion UDP 握手") {
                try await Task.detached(priority: .userInitiated) { [connectInfo] in
                    // Local PS5 Takion runs on UDP 9296 (control/session init is TCP 9295).
                    // Unit-test mocks may use a custom shared port.
                    let takionPort: UInt16 = connectInfo.port == 9295 ? 9296 : connectInfo.port
                    let transport = try PSTakionTransport(host: connectInfo.host, port: takionPort)
                    try transport.handshake(timeoutMilliseconds: 5_000)
                    return transport
                }.value
            }
            try Task.checkCancellation()
            lock.withLock { takionTransport = transport }

            setSetupStage(.streamSetup)
            let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) })
            lock.withLock { handshakeKey = key }
            let setup = try await withStage("BANG/STREAMINFO 握手") {
                try await Task.detached(priority: .userInitiated) { [connectInfo, nonce = response.nonce, key] in
                    try Self.performStreamSetup(
                        transport: transport,
                        channel: channel,
                        connectInfo: connectInfo,
                        nonce: nonce,
                        handshakeKey: key
                    )
                }.value
            }
            try Task.checkCancellation()

            let receiver = PSVideoReceiver(
                streamInfo: setup.streamInfo,
                codec: connectInfo.videoCodec,
                sink: self
            )
            receiver.packetStats = packetStats
            receiver.decodeStats = decodeStats
            receiver.onCorruptFrame = { [weak transport] start, end in
                try? transport?.sendCorruptFrame(start: start, end: end)
            }
            receiver.onIDRRequest = { [weak transport] in
                try? transport?.sendIDRRequest()
            }
            receiver.onDecoderError = { [weak self] message in
                self?.fail(with: .connectionFailed(message))
            }
            lock.withLock { videoReceiver = receiver }
            let audioHeaderHex = setup.streamInfo.audioHeader.map { String(format: "%02x", $0) }.joined()
            let parsedAudioHeader = PSAudioHeader(data: setup.streamInfo.audioHeader)
            let audioHeader = parsedAudioHeader ?? .fallback
            PSDebugLog.log("audio header raw=\(audioHeaderHex) parsed=\(parsedAudioHeader != nil) channels=\(audioHeader.channels) bits=\(audioHeader.bits) rate=\(audioHeader.rate) frameSize=\(audioHeader.frameSize)")
            let audio = PSAudioReceiver(
                header: audioHeader,
                sink: self,
                onConcealed: { [weak self] in
                    self?.recordConcealedAudioFrame()
                }
            )
            lock.withLock {
                audioReceiver = audio
                _statistics.audioCodec = "Opus"
                _statistics.audioSampleRate = Int(audioHeader.rate)
                _statistics.audioChannels = Int(audioHeader.channels)
                _statistics.audioConcealedFrames = 0
            }
            setPhase(.waitingForFirstFrame)
            setSetupStage(.waitingForFirstFrame)

            let task = Task.detached(priority: .userInitiated) { [weak self, transport] in
                while !Task.isCancelled {
                    do {
                        guard let incoming = try transport.receiveIncoming(timeoutMilliseconds: 1_000) else {
                            continue
                        }
                        switch incoming {
                        case .video(let packet):
                            self?.recordVideoBytes(packet.data.count)
                            self?.dispatchVideo(packet)
                        case .audio(let packet):
                            if packet.isHaptics {
                                self?.dispatchHaptics(packet)
                            } else {
                                self?.recordAudioBytes(packet.data.count)
                                self?.dispatchAudio(packet)
                            }
                        case .data:
                            break
                        case .triggerEffects(let effects):
                            self?.dispatchTriggerEffects(effects)
                        }
                    } catch {
                        if Task.isCancelled { break }
                        PSDebugLog.log("takion receiver stopped: \(error)")
                        let mapped = Self.mapError(error)
                        self?.fail(with: mapped)
                        break
                    }
                }
            }
            lock.withLock { receiverTask = task }

            // Controller input: feedback state carries sticks, feedback history carries buttons.
            let pendingState = lock.withLock { pendingControllerState }
            let sender = PSControllerSender(transport: transport, initialState: pendingState)
            lock.withLock {
                controllerSender = sender
                sender.start()
            }

            let feedback = Task.detached(priority: .utility) { [weak self, transport, packetStats] in
                var tick = 0
                let heartbeat = PSTakionProtobuf.encode(.heartbeat)
                // Chiaki clamps reported loss to 5% so the console's adaptive
                // bitrate doesn't collapse over a transient loss burst.
                let maxReportedLoss = 0.05
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled else { break }
                    let measured = packetStats.take()
                    self?.recordPacketLoss(received: measured.received, lost: measured.lost)
                    var received = measured.received
                    var lost = measured.lost
                    let total = received + lost
                    if total > 0, Double(lost) / Double(total) > maxReportedLoss {
                        lost = UInt64(Double(total) * maxReportedLoss)
                        received = total - lost
                    }
                    try? transport.sendCongestion(
                        received: UInt16(truncatingIfNeeded: received),
                        lost: UInt16(truncatingIfNeeded: lost)
                    )
                    tick += 1
                    if tick % 5 == 0 {
                        // Chiaki sends a Takion HEARTBEAT once per second.
                        try? transport.sendData(heartbeat, channel: 1, chunkFlags: 1)
                    }
                }
            }
            lock.withLock { feedbackTask = feedback }

            // The console sends ctrl heartbeat requests; if we stop reading the control
            // channel it receives no reply and ends the session after roughly 30 seconds.
            let control = Task.detached(priority: .utility) { [weak self, channel] in
                while !Task.isCancelled {
                    do {
                        _ = try channel.pumpIncoming(timeoutMilliseconds: 1_000)
                    } catch {
                        if Task.isCancelled { break }
                        PSDebugLog.log("ctrl listener stopped: \(error)")
                        let failure = (error as? PSStreamError) ?? .connectionFailed("PlayStation 控制通道已断开。")
                        self?.fail(with: failure)
                        break
                    }
                }
            }
            lock.withLock { controlTask = control }
            return
        } catch {
            let mapped = Self.mapError(error)
            setPhase(.failed(mapped))
            throw mapped
        }
    }

    /// Runs the post-Takion BANG / ECDH / STREAMINFO handshake.
    private static func performStreamSetup(
        transport: PSTakionTransport,
        channel: PSControlChannel,
        connectInfo: PSStreamConnectInfo,
        nonce: Data,
        handshakeKey: Data
    ) throws -> (secret: Data, streamInfo: PSTakionStreamInfo) {
        let ecdh = try PSECDH()
        let launchSpecSessionID = channel.sessionID ?? PSStreamSession.fallbackSessionID()
        let launchSpecJSON = PSLaunchSpec.format(
            sessionID: launchSpecSessionID,
            width: connectInfo.resolution.width,
            height: connectInfo.resolution.height,
            bandwidthKbps: connectInfo.maxBitrateKbps,
            videoCodec: connectInfo.videoCodec.launchSpecVideoCodec,
            dynamicRange: connectInfo.videoCodec.launchSpecDynamicRange,
            handshakeKey: handshakeKey
        )
        guard var launchSpecData = launchSpecJSON.data(using: .utf8) else {
            throw PSStreamError.protocolViolation("Could not encode the LaunchSpec.")
        }
        // Chiaki encrypts the trailing NUL byte as part of the LaunchSpec.
        launchSpecData.append(0)
        // Chiaki encrypts an all-zero buffer to obtain the RPCrypt keystream,
        // then XORs it with the LaunchSpec JSON bytes before Base64 encoding.
        let keyStream = try channel.encryptLaunchSpec(Data(count: launchSpecData.count))
        let streamBytes = [UInt8](keyStream)
        let plainBytes = [UInt8](launchSpecData)
        var xored = [UInt8](repeating: 0, count: plainBytes.count)
        for i in 0..<plainBytes.count {
            xored[i] = streamBytes[i] ^ plainBytes[i]
        }
        let launchSpecBase64 = Data(xored).base64EncodedString()
        PSDebugLog.log("LaunchSpec JSON=\(launchSpecJSON) b64Len=\(launchSpecBase64.count)")

        let big = PSTakionProtobuf.encodeBig(
            clientVersion: 12,
            sessionKey: launchSpecSessionID,
            launchSpec: launchSpecBase64,
            encryptedKey: Data(count: 4),
            ecdhPublicKey: ecdh.localPublicKey(),
            ecdhSignature: ecdh.signature(handshakeKey: handshakeKey)
        )
        try transport.sendBigMessage(big)

        var earlyStreamInfo: Data?
        var bangMessage: Data?
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            guard let message = try transport.receiveDataMessage(timeoutMilliseconds: 1_000) else { continue }
            if bangMessage == nil {
                if try PSTakionProtobuf.messageType(message) == PSTakionMessageType.bang.rawValue {
                    bangMessage = message
                    break
                } else if try PSTakionProtobuf.messageType(message) == PSTakionMessageType.streamInfo.rawValue {
                    earlyStreamInfo = message
                    continue
                }
            }
        }
        guard let bangMessage else {
            throw PSStreamError.connectionFailed("The console did not send a BANG handshake.")
        }
        let bang = try PSTakionProtobuf.decodeBang(bangMessage)
        PSDebugLog.log("BANG version=\(bang.serverVersion) token=\(bang.token) versionAccepted=\(bang.versionAccepted) encryptedKeyAccepted=\(bang.encryptedKeyAccepted) bangSession=\(bang.sessionKey) ctrlSession=\(channel.sessionID ?? "nil") ctrlFallback=\(channel.sessionIDIsFallback) launchSpec=\(launchSpecJSON.prefix(120)) bigLen=\(big.count)")
        guard bang.versionAccepted else {
            throw PSStreamError.protocolViolation("The console rejected the stream protocol version.")
        }
        guard bang.encryptedKeyAccepted else {
            throw PSStreamError.protocolViolation("The console rejected the encrypted session key (ctrlSession=\(channel.sessionID ?? "nil"), fallback=\(channel.sessionIDIsFallback), bangSession=\(bang.sessionKey)).")
        }
        let secret = try ecdh.deriveSecret(
            remotePublicKey: bang.ecdhPublicKey,
            remoteSignature: bang.ecdhSignature,
            handshakeKey: handshakeKey
        )
        let localCrypt = try PSGKCrypt(index: 2, handshakeKey: handshakeKey, ecdhSecret: secret)
        let remoteCrypt = try PSGKCrypt(index: 3, handshakeKey: handshakeKey, ecdhSecret: secret)
        transport.enableCrypt(local: localCrypt, remote: remoteCrypt)

        var streamInfoData = earlyStreamInfo
        let streamDeadline = Date().addingTimeInterval(10)
        while streamInfoData == nil, Date() < streamDeadline {
            guard let message = try transport.receiveDataMessage(timeoutMilliseconds: 1_000) else { continue }
            if try PSTakionProtobuf.messageType(message) == PSTakionMessageType.streamInfo.rawValue {
                streamInfoData = message
            }
        }
        guard let streamInfoData else {
            throw PSStreamError.connectionFailed("The console did not send STREAMINFO.")
        }
        let streamInfo = try PSTakionProtobuf.decodeStreamInfo(streamInfoData)
        guard !streamInfo.resolutions.isEmpty, !streamInfo.audioHeader.isEmpty else {
            throw PSStreamError.protocolViolation("The console STREAMINFO is incomplete.")
        }

        // Acknowledge stream info, announce a controller, and enable microphone input.
        let streamInfoAck = PSTakionProtobuf.encode(.streamInfoAck)
        try transport.sendData(streamInfoAck, channel: 9, chunkFlags: 1)
        let controller = PSTakionProtobuf.encodeControllerConnection(connected: true, controllerType: 2)
        try transport.sendData(controller, channel: 1, chunkFlags: 1)
        let microphone = PSTakionProtobuf.encodeAudioStreamInfo(audioHeader: PSLaunchSpec.microphoneAudioHeader)
        try transport.sendData(microphone, channel: 1, chunkFlags: 1)
        // Kick off the feedback/congestion stream; the console needs these before
        // it starts sending audio/video packets.
        try transport.sendFeedbackState(sequence: 0)
        try transport.sendCongestion(received: 0, lost: 0)
        return (secret, streamInfo)
    }

    private static func fallbackSessionID() -> String {
        // Chiaki/PeaSyo format: an uptime timestamp followed by Base64 of 48 random bytes.
        let seconds = Int(ProcessInfo.processInfo.systemUptime)
        let random = Data((0..<48).map { _ in UInt8.random(in: 0...255) })
        return "\(seconds)\(random.base64EncodedString())"
    }

    /// Sends Chiaki's GoToBed control message (0x50) so the console enters Rest Mode.
    /// The control channel stays usable until `stop()` is called, so callers can send
    /// this before tearing the session down. Returns true when the message was sent.
    public func goToBed() async -> Bool {
        let channel = lock.withLock { controlChannel }
        guard let channel else { return false }
        return await Task.detached(priority: .userInitiated) {
            do {
                try channel.sendGotoBed()
                return true
            } catch {
                PSDebugLog.log("ctrl goto bed failed: \(error)")
                return false
            }
        }.value
    }

    public func stop() async {
        setPhase(.disconnecting)
        let (channel, transport, task, feedback, control, sender) = lock.withLock { () -> (PSControlChannel?, PSTakionTransport?, Task<Void, Never>?, Task<Void, Never>?, Task<Void, Never>?, PSControllerSender?) in
            let currentChannel = controlChannel
            let currentTransport = takionTransport
            let currentTask = receiverTask
            let currentFeedback = feedbackTask
            let currentControl = controlTask
            let currentSender = controllerSender
            controlChannel = nil
            takionTransport = nil
            receiverTask = nil
            feedbackTask = nil
            controlTask = nil
            controllerSender = nil
            hapticsReceiver = nil
            audioReceiver = nil
            videoReceiver = nil
            return (currentChannel, currentTransport, currentTask, currentFeedback, currentControl, currentSender)
        }
        feedback?.cancel()
        task?.cancel()
        control?.cancel()
        sender?.stop()
        channel?.closeSocket()
        transport?.close()
        setPhase(.idle)
    }

    private func dispatchVideo(_ packet: PSTakionAVPacket) {
        let receiver = lock.withLock { videoReceiver }
        receiver?.handle(packet)
    }

    private func dispatchHaptics(_ packet: PSTakionAVPacket) {
        let receiver = lock.withLock { hapticsReceiver }
        receiver?.handle(packet)
    }

    private func dispatchAudio(_ packet: PSTakionAVPacket) {
        let receiver = lock.withLock { audioReceiver }
        receiver?.handle(packet)
    }

    private func dispatchTriggerEffects(_ effects: PSTriggerEffects) {
        let handler = lock.withLock { triggerEffectsHandler }
        handler?(effects)
    }

    /// Receives decoded PCM frames from the internal Opus decoder and forwards them to the app sink.
    public func receive(_ frame: PSAudioFrame) {
        let sink = lock.withLock { audioSink }
        sink?.receive(frame)
    }

    private func recordVideoBytes(_ count: Int) {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        videoByteWindowCount += count
        let elapsed = now - videoByteWindowStart
        if elapsed >= 1 {
            _statistics.bitrateMbps = Double(videoByteWindowCount) * 8 / elapsed / 1_000_000
            videoByteWindowCount = 0
            videoByteWindowStart = now
        }
        lock.unlock()
    }

    private func recordAudioBytes(_ count: Int) {
        let now = Date().timeIntervalSinceReferenceDate
        lock.lock()
        audioByteWindowCount += count
        let elapsed = now - audioByteWindowStart
        if elapsed >= 1 {
            _statistics.audioBitrateMbps = Double(audioByteWindowCount) * 8 / elapsed / 1_000_000
            audioByteWindowCount = 0
            audioByteWindowStart = now
        }
        lock.unlock()
    }

    private func recordConcealedAudioFrame() {
        lock.withLock {
            _statistics.audioConcealedFrames = (_statistics.audioConcealedFrames ?? 0) + 1
        }
    }

    private func recordPacketLoss(received: UInt64, lost: UInt64) {
        guard received > 0 || lost > 0 else { return }
        let now = Date().timeIntervalSinceReferenceDate
        lock.withLock {
            lossWindowReceived &+= received
            lossWindowLost &+= lost
            let elapsed = now - lossWindowStart
            guard elapsed >= 1 else { return }
            let total = lossWindowReceived + lossWindowLost
            if total > 0 {
                _statistics.packetLossPercent = Double(lossWindowLost) / Double(total) * 100
            }
            lossWindowReceived = 0
            lossWindowLost = 0
            lossWindowStart = now
        }
    }

    /// Receives decoded frames from the internal H.264 decoder and forwards them to the app sink.
    public func receive(_ frame: PSVideoFrame) {
        let width = CVPixelBufferGetWidth(frame.pixelBuffer)
        let height = CVPixelBufferGetHeight(frame.pixelBuffer)
        let now = Date().timeIntervalSinceReferenceDate
        let (sink, shouldAdvance) = lock.withLock { () -> ((any PSVideoFrameSink)?, Bool) in
            _statistics.width = width
            _statistics.height = height
            lastFrameTime = now
            frameWindowCount += 1
            let elapsed = now - frameWindowStart
            if elapsed >= 0.5 {
                _statistics.framesPerSecond = Double(frameWindowCount) / elapsed
                if let decodeMs = decodeStats.takeAverageMilliseconds() {
                    _statistics.decodeLatencyMs = decodeMs
                }
                frameWindowCount = 0
                frameWindowStart = now
            }
            let advance = _phase == .waitingForFirstFrame
            if advance {
                _phase = .streaming
                _setupStage = .streaming
            }
            return (videoSink, advance)
        }
        _ = shouldAdvance
        sink?.receive(frame)
    }

    public func setVideoSink(_ sink: (any PSVideoFrameSink)?) {
        lock.withLock { videoSink = sink }
    }

    public func setAudioSink(_ sink: (any PSAudioFrameSink)?) {
        lock.withLock { audioSink = sink }
    }

    public func setHapticsSink(_ sink: (any PSHapticsFrameSink)?) {
        lock.withLock {
            hapticsSink = sink
            hapticsReceiver = sink.map { PSHapticsReceiver(sink: $0) }
        }
    }

    /// Receives DualSense adaptive-trigger effects delivered over Takion DATA.
    public func setTriggerEffectsHandler(_ handler: (@Sendable (PSTriggerEffects) -> Void)?) {
        lock.withLock { triggerEffectsHandler = handler }
    }

    public func send(_ state: PSControllerState) {
        let sender = lock.withLock { () -> PSControllerSender? in
            pendingControllerState = state
            return controllerSender
        }
        sender?.setState(state)
    }

    private func setPhase(_ phase: PSStreamPhase) {
        lock.withLock { _phase = phase }
    }

    /// Records the first terminal failure from a background transport/decoder task
    /// without overwriting an explicit disconnect or a previous failure.
    private func fail(with error: PSStreamError) {
        let applied = lock.withLock { () -> Bool in
            switch _phase {
            case .failed, .idle, .disconnecting:
                return false
            default:
                _phase = .failed(error)
                return true
            }
        }
        if applied {
            PSDebugLog.log("PS stream failed: \(error)")
        }
    }

    private func setSetupStage(_ stage: PSStreamSetupStage) {
        lock.withLock { _setupStage = stage }
    }

    private func withStage<T>(_ stage: String, _ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            let mapped = Self.mapError(error)
            throw PSStreamError.connectionFailed("[\(stage)] \(mapped.localizedDescription)")
        }
    }

    private static func mapError(_ error: Error) -> PSStreamError {
        if let streamError = error as? PSStreamError {
            return streamError
        }
        if error is CancellationError {
            return .cancelled
        }
        return .connectionFailed(error.localizedDescription)
    }
}
