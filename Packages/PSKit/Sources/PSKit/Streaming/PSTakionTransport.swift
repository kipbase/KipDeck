import Darwin
import Foundation

/// UDP Takion transport handshake for PS5 Remote Play (protocol version 12).
///
/// The handshake exchanges INIT / INIT_ACK / COOKIE / COOKIE_ACK control packets.
/// Audio/video and encrypted protobuf data are exchanged on the same socket after
/// the ECDH stream setup.
enum PSTakionIncoming {
    case data(Data)
    case video(PSTakionAVPacket)
    case audio(PSTakionAVPacket)
    case triggerEffects(PSTriggerEffects)
}

struct PSTakionAVPacket: Sendable {
    let isVideo: Bool
    let isHaptics: Bool
    let usesNaluInfoStructs: Bool
    let packetIndex: UInt16
    let frameIndex: UInt16
    let unitIndex: UInt16
    let unitsInFrameTotal: UInt16
    let unitsInFrameFEC: UInt16
    let codec: UInt8
    let keyPos: UInt64
    let adaptiveStreamIndex: UInt8
    let data: Data
}

final class PSTakionTransport: @unchecked Sendable {
    enum PacketType: UInt8 {
        case control = 0
        case feedbackHistory = 1
        case video = 2
        case audio = 3
        case handshake = 4
        case congestion = 5
        case feedbackState = 6
        case clientInfo = 8
    }

    enum ChunkType: UInt8 {
        case data = 0
        case initRequest = 1
        case initAck = 2
        case dataAck = 3
        case cookie = 0xa
        case cookieAck = 0xb
    }

    static let aRWND: UInt32 = 0x19000
    static let outboundStreams: UInt16 = 0x64
    static let inboundStreams: UInt16 = 0x64
    static let messageHeaderSize = 0x10
    static let cookieSize = 0x20

    let fd: Int32
    let tagLocal: UInt32
    var tagRemote: UInt32 = 0
    var remoteInitialSequence: UInt32 = 0
    private var seqNumLocal: UInt32 = 0
    private var keyState = PSKeyState()
    private var keyPositionLocal: UInt64 = 0
    private var localCrypt: PSGKCrypt?
    private var remoteCrypt: PSGKCrypt?
    private var receivedChunks: [UInt16: Data] = [:]
    private let sendLock = NSLock()
    private var closed = false
    private var videoQueue: PSReorderQueue<PSTakionAVPacket>?
    private var readyVideoPackets: [PSTakionAVPacket] = []
    private var videoQueueHeadWaitStartUs: UInt64 = 0
    private var videoQueueHeadWaitSeq: UInt16 = 0
    private static let videoReorderTimeoutUs: UInt64 = 16_000

    init(host: String, port: UInt16) throws {
        let addresses = try PSSocket.resolve(host: host, port: port, sockType: SOCK_DGRAM)
        guard var address = addresses.first else {
            throw PSStreamError.connectionFailed("The console address could not be resolved.")
        }
        let socketFD = socket(Int32(address.family), SOCK_DGRAM, IPPROTO_UDP)
        guard socketFD >= 0 else {
            throw PSStreamError.connectionFailed("Could not create the UDP stream socket.")
        }
        var receiveBuffer: Int32 = Int32(Self.aRWND)
        setsockopt(socketFD, SOL_SOCKET, SO_RCVBUF, &receiveBuffer, socklen_t(MemoryLayout<Int32>.size))
        let connected = withUnsafePointer(to: &address.storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(socketFD, $0, address.length)
            }
        }
        guard connected == 0 else {
            Darwin.close(socketFD)
            throw PSStreamError.connectionFailed("Could not connect the UDP stream socket.")
        }
        self.fd = socketFD
        var localTag = UInt32.random(in: 1...UInt32.max)
        if localTag == 0 { localTag = 0x4823 }
        self.tagLocal = localTag
        self.seqNumLocal = localTag
    }

    deinit {
        close()
    }

    func close() {
        guard !closed else { return }
        closed = true
        Darwin.close(fd)
    }

    func handshake(timeoutMilliseconds: Int = 5_000) throws {
        guard tagRemote == 0 else { return }
        var initAck: InitAck?
        for attempt in 0..<3 {
            if attempt > 0 {
                Thread.sleep(forTimeInterval: 0.15)
            }
            try sendInit()
            if let ack = try receiveInitAck(timeoutMilliseconds: timeoutMilliseconds) {
                initAck = ack
                break
            }
        }
        guard let initAck else {
            throw PSStreamError.connectionFailed("The console did not answer the Takion handshake.")
        }
        guard initAck.tag != 0 else {
            throw PSStreamError.protocolViolation("The console returned an empty Takion tag.")
        }
        guard initAck.outboundStreams > 0, initAck.inboundStreams > 0,
              initAck.outboundStreams <= Self.inboundStreams,
              initAck.inboundStreams >= Self.outboundStreams else {
            throw PSStreamError.protocolViolation("The console returned invalid Takion stream limits.")
        }
        tagRemote = initAck.tag
        remoteInitialSequence = initAck.tag

        var cookieAcknowledged = false
        for attempt in 0..<3 {
            if attempt > 0 {
                Thread.sleep(forTimeInterval: 0.15)
            }
            try sendCookie(initAck.cookie)
            if try receiveCookieAck(timeoutMilliseconds: timeoutMilliseconds) {
                cookieAcknowledged = true
                break
            }
        }
        guard cookieAcknowledged else {
            throw PSStreamError.connectionFailed("The console did not acknowledge the Takion cookie.")
        }
    }

    private struct InitAck {
        let tag: UInt32
        let outboundStreams: UInt16
        let inboundStreams: UInt16
        let cookie: Data
    }

    private func sendInit() throws {
        var payload = Data()
        payload.appendBigEndian(tagLocal)
        payload.appendBigEndian(Self.aRWND)
        payload.appendBigEndian(Self.outboundStreams)
        payload.appendBigEndian(Self.inboundStreams)
        payload.appendBigEndian(tagLocal)
        let packet = makeControlPacket(tag: 0, chunkType: .initRequest, payload: payload)
        try sendRaw(packet)
    }

    private func sendCookie(_ cookie: Data) throws {
        let packet = makeControlPacket(tag: tagRemote, chunkType: .cookie, payload: cookie)
        try sendRaw(packet)
    }

    private func makeControlPacket(tag: UInt32, chunkType: ChunkType, payload: Data) -> Data {
        var packet = Data([PacketType.control.rawValue])
        packet.append(tag.bigEndianBytes)
        packet.append(Data(count: 4)) // GMAC for encrypted data messages
        packet.append(UInt32(0).bigEndianBytes) // key position
        packet.append(chunkType.rawValue)
        packet.append(0) // flags
        packet.append(UInt16(payload.count + 4).bigEndianBytes)
        packet.append(payload)
        return packet
    }

    private func receiveInitAck(timeoutMilliseconds: Int) throws -> InitAck? {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { return nil }
            guard let packet = try receiveRaw(timeoutMilliseconds: remaining) else { continue }
            guard packet.count >= 1 + Self.messageHeaderSize else { continue }
            let baseType = packet[packet.startIndex]
            guard baseType == PacketType.control.rawValue else { continue }
            let message = try parseMessage(packet.dropFirst())
            guard message.chunkType == ChunkType.initAck.rawValue, message.chunkFlags == 0 else { continue }
            guard message.payload.count == Self.messageHeaderSize + Self.cookieSize else { continue }
            let payload = [UInt8](message.payload)
            let ack = InitAck(
                tag: readUInt32BE(payload, 0),
                outboundStreams: readUInt16BE(payload, 8),
                inboundStreams: readUInt16BE(payload, 10),
                cookie: Data(payload[16..<(16 + Self.cookieSize)])
            )
            return ack
        }
    }

    private func receiveCookieAck(timeoutMilliseconds: Int) throws -> Bool {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { return false }
            guard let packet = try receiveRaw(timeoutMilliseconds: remaining) else { continue }
            guard packet.count >= 1 + Self.messageHeaderSize else { continue }
            let baseType = packet[packet.startIndex]
            guard baseType == PacketType.control.rawValue else { continue }
            let message = try parseMessage(packet.dropFirst())
            if message.chunkType == ChunkType.initAck.rawValue {
                continue
            }
            return message.chunkType == ChunkType.cookieAck.rawValue
                && message.chunkFlags == 0
                && message.payload.isEmpty
        }
    }

    private struct TakionMessage {
        let tag: UInt32
        let keyPositionLow: UInt32
        let chunkType: UInt8
        let chunkFlags: UInt8
        let payload: Data
    }

    private func parseMessage(_ data: Data) throws -> TakionMessage {
        let bytes = [UInt8](data)
        guard bytes.count >= Self.messageHeaderSize else {
            throw PSStreamError.protocolViolation("The console sent a truncated Takion control message.")
        }
        let tag = readUInt32BE(bytes, 0)
        guard tag == tagLocal else {
            throw PSStreamError.protocolViolation("The console sent a Takion message with an unexpected tag.")
        }
        let keyPositionLow = readUInt32BE(bytes, 8)
        let chunkType = bytes[12]
        let chunkFlags = bytes[13]
        let payloadSize = Int(readUInt16BE(bytes, 14))
        guard payloadSize >= 4, bytes.count == payloadSize + 12 else {
            throw PSStreamError.protocolViolation("The console sent a Takion message with an invalid size.")
        }
        let payload = Data(bytes[16..<bytes.count])
        return TakionMessage(
            tag: tag,
            keyPositionLow: keyPositionLow,
            chunkType: chunkType,
            chunkFlags: chunkFlags,
            payload: payload
        )
    }

    // MARK: - Encrypted Takion data messages

    /// Installs the post-BANG GKCrypt instances (index 2 local, index 3 remote).
    func enableCrypt(local: PSGKCrypt, remote: PSGKCrypt) {
        localCrypt = local
        remoteCrypt = remote
        keyPositionLocal = 0
        keyState = PSKeyState()
    }

    /// Sends a protobuf message as a Takion DATA message on the given channel.
    func sendData(_ data: Data, channel: UInt16 = 1, chunkFlags: UInt8 = 1, continuation: Bool = false) throws {
        try sendLock.withLock {
            let keyPos = advanceKeyPosition(dataSize: data.count)
            let dataHeaderSize = continuation ? 8 : 9
            let payloadSize = dataHeaderSize + data.count
            var packet = Data([PacketType.control.rawValue])
            packet.append(makeMessageHeader(tag: tagRemote, keyPos: keyPos, chunkType: .data, chunkFlags: chunkFlags, payloadSize: payloadSize))
            packet.append(makeDataHeader(channel: channel, continuation: continuation))
            packet.append(data)
            if let localCrypt {
                let mac = computePacketMAC(packet, keyPos: keyPos, crypt: localCrypt, maskingKeyPosition: true)
                packet.replaceSubrange(5..<9, with: mac)
            }
            try sendRaw(packet)
        }
    }

    /// Sends a v12 FeedbackState packet (base type 6). The 28-byte payload is
    /// GKCrypt-encrypted and the 4-byte GMAC covers the whole packet.
    func sendFeedbackState(sequence: UInt16, state: PSControllerState = .neutral) throws {
        let payload = Self.feedbackPayload(for: state)
        try sendFeedbackPacket(type: .feedbackState, sequence: sequence, headerByte3: 0, payload: payload)
    }

    /// Sends a feedback history packet (base type 1) carrying controller button events.
    /// `eventCount` is the number of events in `payload` (packed as count - 1).
    func sendFeedbackHistory(sequence: UInt16, eventCount: UInt8, payload: Data) throws {
        let encodedCount = eventCount > 0 ? eventCount - 1 : 0
        try sendFeedbackPacket(type: .feedbackHistory, sequence: sequence, headerByte3: encodedCount, payload: payload)
    }

    private func sendFeedbackPacket(type: PacketType, sequence: UInt16, headerByte3: UInt8, payload: Data) throws {
        try sendLock.withLock {
            let keyPos = advanceKeyPosition(dataSize: payload.count + 16)
            var encrypted = payload
            if let localCrypt {
                encrypted = localCrypt.crypt(keyPosition: keyPos + 16, data: payload)
            }
            var packet = Data([type.rawValue])
            packet.append(sequence.bigEndianBytes)
            packet.append(headerByte3)
            packet.append(UInt32(truncatingIfNeeded: keyPos).bigEndianBytes)
            packet.append(Data(count: 4))
            packet.append(encrypted)
            if let localCrypt {
                let mac = localCrypt.gmac(keyPosition: keyPos, data: packet)
                packet.replaceSubrange(8..<12, with: mac)
            }
            try sendRaw(packet)
        }
    }

    /// Sends a 15-byte congestion control packet (base type 5).
    func sendCongestion(received: UInt16 = 0, lost: UInt16 = 0) throws {
        try sendLock.withLock {
            let keyPos = advanceKeyPosition(dataSize: 15)
            var packet = Data([PacketType.congestion.rawValue])
            packet.append(UInt16(0).bigEndianBytes)
            packet.append(received.bigEndianBytes)
            packet.append(lost.bigEndianBytes)
            packet.append(Data(count: 4))
            packet.append(UInt32(truncatingIfNeeded: keyPos).bigEndianBytes)
            if let localCrypt {
                var masked = [UInt8](packet)
                masked.replaceSubrange(7..<11, with: [0, 0, 0, 0])
                masked.replaceSubrange(11..<15, with: [0, 0, 0, 0])
                let mac = localCrypt.gmac(keyPosition: keyPos, data: Data(masked))
                packet.replaceSubrange(7..<11, with: mac)
            }
            try sendRaw(packet)
        }
    }

    /// Feedback payload with motion, orientation and stick axes overlaid on the
    /// neutral DualSense state (protocol v12, laid out like Chiaki's formatter).
    static func feedbackPayload(for state: PSControllerState) -> Data {
        var payload = Data()
        payload.reserveCapacity(0x1c)
        payload.append(0xa0)

        let motion = state.motion
        appendMotionValue(motion.gyroX, fallback: 0, min: -30, max: 30, to: &payload)
        appendMotionValue(motion.gyroY, fallback: 0, min: -30, max: 30, to: &payload)
        appendMotionValue(motion.gyroZ, fallback: 0, min: -30, max: 30, to: &payload)
        appendMotionValue(motion.accelX, fallback: 0, min: -5, max: 5, to: &payload)
        appendMotionValue(motion.accelY, fallback: 1, min: -5, max: 5, to: &payload)
        appendMotionValue(motion.accelZ, fallback: 0, min: -5, max: 5, to: &payload)

        let quaternion = compressedQuaternion(
            x: motion.orientationX,
            y: motion.orientationY,
            z: motion.orientationZ,
            w: motion.orientationW
        )
        payload.append(UInt8(quaternion & 0xff))
        payload.append(UInt8((quaternion >> 8) & 0xff))
        payload.append(UInt8((quaternion >> 16) & 0xff))
        payload.append(UInt8((quaternion >> 24) & 0xff))

        let clamp: (Float) -> Int16 = { value in
            let safe = value.isFinite ? value : 0
            let clamped = max(-1, min(1, safe))
            return Int16((clamped * 32_767).rounded())
        }
        let values: [Int16] = [
            clamp(state.leftStickX),
            clamp(state.leftStickY),
            clamp(state.rightStickX),
            clamp(state.rightStickY),
        ]
        for value in values {
            let bits = UInt16(bitPattern: value)
            payload.append(UInt8(bits >> 8))
            payload.append(UInt8(bits & 0xff))
        }

        // v12 trailer
        payload.append(contentsOf: [0x00, 0x00, 0x01])
        return payload
    }

    /// Neutral DualSense feedback payload matching Chiaki's idle controller state.
    static func idleFeedbackPayload() -> Data {
        feedbackPayload(for: .neutral)
    }

    private static func appendMotionValue(
        _ value: Float,
        fallback: Float,
        min lower: Float,
        max upper: Float,
        to payload: inout Data
    ) {
        let safe = value.isFinite ? value : fallback
        let clamped = max(lower, min(upper, safe))
        let normalized = (clamped - lower) / (upper - lower)
        let encoded = UInt16(max(0, min(65_535, normalized * 65_535)))
        payload.append(UInt8(encoded & 0xff))
        payload.append(UInt8(encoded >> 8))
    }

    /// Packs a unit quaternion the same way Chiaki / DualSense feedback expects:
    /// largest component index and sign in the low bits, then three 9-bit components.
    static func compressedQuaternion(x: Float, y: Float, z: Float, w: Float) -> UInt32 {
        var q = [x, y, z, w]
        if !q.allSatisfy(\.isFinite) {
            q = [0, 0, 0, 1]
        }

        var largest = 0
        for index in 1..<4 where abs(q[index]) > abs(q[largest]) {
            largest = index
        }

        var packed = UInt32((q[largest] < 0 ? 1 : 0) | (largest << 1))
        let sqrtHalf = Float(0.7071067811865476)
        for index in 0..<3 {
            let componentIndex = index < largest ? index : index + 1
            var value = min(max(q[componentIndex], -sqrtHalf), sqrtHalf)
            value += sqrtHalf
            value *= 511 / (2 * sqrtHalf)
            packed |= UInt32(value) << (3 + index * 9)
        }
        return packed
    }

    /// Sends a large payload split into MTU-sized Takion DATA chunks (channel 1).
    func sendBigMessage(_ message: Data, mtu: Int = 1_280) throws {
        // Match Chiaki: Takion DATA packets must not exceed MTU - 50 bytes.
        // The first fragment carries a 9-byte data header (26 bytes total overhead);
        // continuation fragments carry an 8-byte header (25 bytes total).
        let payloadBudget = max(64, mtu - 50)
        var offset = 0
        var first = true
        while offset < message.count {
            let headerSize = first ? 26 : 25
            let remaining = message.count - offset
            let isLast = remaining + headerSize <= payloadBudget
            let chunkSize = isLast ? remaining : payloadBudget - headerSize
            let chunk = message.subdata(in: offset..<(offset + chunkSize))
            try sendData(chunk, channel: 1, chunkFlags: isLast ? 1 : 0, continuation: !first)
            offset += chunkSize
            first = false
        }
    }

    /// Waits for a complete Takion protobuf DATA message, acknowledging received data packets.
    func receiveDataMessage(timeoutMilliseconds: Int) throws -> Data? {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { return nil }
            switch try receiveIncoming(timeoutMilliseconds: remaining) {
            case .data(let data):
                return data
            case .video, .audio, .triggerEffects, nil:
                continue
            }
        }
    }

    /// Receives the next control DATA message or decrypted audio/video packet.
    /// Video packets are reordered by packetIndex with a short timeout, matching
    /// Chiaki's Takion AV reorder queue so WiFi jitter doesn't drop usable frames.
    func receiveIncoming(timeoutMilliseconds: Int) throws -> PSTakionIncoming? {
        let deadline = Date().addingTimeInterval(Double(timeoutMilliseconds) / 1000)
        while true {
            flushVideoQueueWithTimeout()
            if !readyVideoPackets.isEmpty {
                return .video(readyVideoPackets.removeFirst())
            }
            let remaining = Int(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { return nil }
            let waitMs = videoReorderWaitMilliseconds()
            guard let packet = try receiveRaw(timeoutMilliseconds: max(1, min(remaining, waitMs))) else {
                flushVideoQueueWithTimeout()
                if !readyVideoPackets.isEmpty {
                    return .video(readyVideoPackets.removeFirst())
                }
                continue
            }
            guard packet.count >= 1 + Self.messageHeaderSize else { continue }
            let bytes = [UInt8](packet)
            let baseType = bytes[0] & 0x0f
            if baseType == PacketType.control.rawValue {
                if let remoteCrypt {
                    guard bytes.count >= 13 else { continue }
                    let keyPosLow = readUInt32BE(bytes, 9)
                    let keyPos = keyState.requestPosition(low: keyPosLow, commit: false)
                    let expected = computePacketMAC(packet, keyPos: keyPos, crypt: remoteCrypt, maskingKeyPosition: true)
                    let actual = Data(bytes[5..<9])
                    guard expected == actual else { continue }
                    keyState.commit(keyPos)
                }
                guard let message = try? parseMessage(packet.dropFirst()) else { continue }
                switch message.chunkType {
                case ChunkType.dataAck.rawValue:
                    continue
                case ChunkType.data.rawValue:
                    guard message.payload.count >= 9 else { continue }
                    let payloadBytes = [UInt8](message.payload)
                    let seqNum = readUInt32BE(payloadBytes, 0)
                    let channel = readUInt16BE(payloadBytes, 4)
                    let dataType = payloadBytes[8]
                    let body = message.payload.subdata(in: 9..<message.payload.count)
                    var assembled = receivedChunks[channel] ?? Data()
                    assembled.append(body)
                    try? sendDataAck(seqNum: seqNum)
                    if message.chunkFlags != 0 {
                        receivedChunks[channel] = nil
                        if dataType == 0 {
                            return .data(assembled)
                        }
                        if dataType == 11, let effects = PSTriggerEffects(payload: assembled) {
                            return .triggerEffects(effects)
                        }
                    } else {
                        receivedChunks[channel] = assembled
                    }
                case ChunkType.dataAck.rawValue:
                    continue
                default:
                    continue
                }
            } else if baseType == PacketType.video.rawValue || baseType == PacketType.audio.rawValue {
                guard bytes.count >= 26 else { continue }
                let isVideo = baseType == PacketType.video.rawValue
                let macOffset = 10
                let keyPosOffset = 14
                let keyPosLow = readUInt32BE(bytes, keyPosOffset)
                let keyPos = keyState.requestPosition(low: keyPosLow, commit: false)
                if let remoteCrypt {
                    let expected = computePacketMAC(packet, keyPos: keyPos, crypt: remoteCrypt, maskingKeyPosition: false)
                    let actual = Data(bytes[macOffset..<(macOffset + 4)])
                    guard expected == actual else { continue }
                    keyState.commit(keyPos)
                }
                var parsed = try parseAVPacket(packet, isVideo: isVideo, keyPos: keyPos)
                if let remoteCrypt {
                    parsed = PSTakionAVPacket(
                        isVideo: parsed.isVideo,
                        isHaptics: parsed.isHaptics,
                        usesNaluInfoStructs: parsed.usesNaluInfoStructs,
                        packetIndex: parsed.packetIndex,
                        frameIndex: parsed.frameIndex,
                        unitIndex: parsed.unitIndex,
                        unitsInFrameTotal: parsed.unitsInFrameTotal,
                        unitsInFrameFEC: parsed.unitsInFrameFEC,
                        codec: parsed.codec,
                        keyPos: parsed.keyPos,
                        adaptiveStreamIndex: parsed.adaptiveStreamIndex,
                        data: remoteCrypt.crypt(keyPosition: keyPos &+ UInt64(PSGKCrypt.blockSize), data: parsed.data)
                    )
                }
                if isVideo {
                    enqueueVideoPacket(parsed)
                    flushVideoQueueWithTimeout()
                    if !readyVideoPackets.isEmpty {
                        return .video(readyVideoPackets.removeFirst())
                    }
                } else {
                    return .audio(parsed)
                }
            }
        }
    }

    private func enqueueVideoPacket(_ packet: PSTakionAVPacket) {
        if videoQueue == nil {
            let begin = packet.packetIndex &- packet.unitIndex
            let queue = PSReorderQueue<PSTakionAVPacket>(sizeExponent: 6, begin: begin)
            queue.dropStrategy = .begin
            videoQueue = queue
            videoQueueHeadWaitStartUs = 0
            videoQueueHeadWaitSeq = begin
        }
        videoQueue?.push(packet.packetIndex, packet) { _, _ in }
    }

    private func flushVideoQueueWithTimeout() {
        let nowUs = DispatchTime.now().uptimeNanoseconds / 1_000
        var madeProgress = true
        while madeProgress {
            madeProgress = false
            guard let queue = videoQueue else { return }
            while let item = queue.pull() {
                readyVideoPackets.append(item.value)
                madeProgress = true
            }
            if madeProgress {
                videoQueueHeadWaitStartUs = 0
            }
            if queue.count == 0 {
                break
            }
            let begin = queue.begin
            if videoQueueHeadWaitStartUs != 0 && begin != videoQueueHeadWaitSeq {
                if PSReorderQueue<PSTakionAVPacket>.isNewer(begin, than: videoQueueHeadWaitSeq) {
                    videoQueueHeadWaitSeq = begin
                } else {
                    videoQueueHeadWaitStartUs = nowUs
                    videoQueueHeadWaitSeq = begin
                    break
                }
            }
            if videoQueueHeadWaitStartUs == 0 {
                videoQueueHeadWaitStartUs = nowUs
                videoQueueHeadWaitSeq = begin
                break
            }
            let elapsed = nowUs >= videoQueueHeadWaitStartUs ? nowUs - videoQueueHeadWaitStartUs : 0
            if elapsed <= Self.videoReorderTimeoutUs {
                break
            }
            var skipped = 0
            while skipped < queue.count, queue.peek(index: skipped) == nil {
                skipped += 1
            }
            if skipped >= queue.count {
                break
            }
            queue.skip(skipped) { _, _ in }
            videoQueueHeadWaitStartUs = 0
            madeProgress = true
        }
    }

    private func videoReorderWaitMilliseconds() -> Int {
        guard let queue = videoQueue, queue.count > 0 else { return Int.max }
        guard videoQueueHeadWaitStartUs != 0 else { return 1 }
        let nowUs = DispatchTime.now().uptimeNanoseconds / 1_000
        let elapsed = nowUs >= videoQueueHeadWaitStartUs ? nowUs - videoQueueHeadWaitStartUs : 0
        if elapsed >= Self.videoReorderTimeoutUs {
            return 1
        }
        let remainingUs = Self.videoReorderTimeoutUs - elapsed
        return max(1, Int((remainingUs + 999) / 1000))
    }

    /// Reports corrupt/missing frame indices to the console (channel 2).
    func sendCorruptFrame(start: UInt16, end: UInt16) throws {
        let message = PSTakionProtobuf.encodeCorruptFrame(start: start, end: end)
        try sendData(message, channel: 2, chunkFlags: 1)
    }

    /// Requests an IDR keyframe from the console (channel 2).
    func sendIDRRequest() throws {
        let message = PSTakionProtobuf.encodeIDRRequest()
        try sendData(message, channel: 2, chunkFlags: 1)
    }

    private func parseAVPacket(_ packet: Data, isVideo: Bool, keyPos: UInt64) throws -> PSTakionAVPacket {
        let bytes = [UInt8](packet)
        let usesNaluInfo = (bytes[0] >> 4) & 1 != 0
        let packetIndex = readUInt16BE(bytes, 1)
        let frameIndex = readUInt16BE(bytes, 3)
        let dword = readUInt32BE(bytes, 5)
        let unitIndex: UInt16
        let total: UInt16
        let fec: UInt16
        if isVideo {
            unitIndex = UInt16((dword >> 21) & 0x7ff)
            total = UInt16(((dword >> 10) & 0x7ff) + 1)
            fec = UInt16(dword & 0x3ff)
        } else {
            unitIndex = UInt16((dword >> 24) & 0xff)
            total = UInt16(((dword >> 16) & 0xff) + 1)
            fec = UInt16(dword & 0xffff)
        }
        let codec = bytes[9]
        let adaptive = isVideo ? (bytes[20] >> 5) : 0
        let isHaptics = !isVideo && bytes.count > 19 && bytes[19] == 0x02
        var offset = 18 // base + 0x11
        if isVideo {
            guard bytes.count >= offset + 3 else { throw PSStreamError.protocolViolation("Takion video packet is truncated.") }
            offset += 3
            guard bytes.count > offset else { throw PSStreamError.protocolViolation("Takion video packet is truncated.") }
            if usesNaluInfo {
                guard bytes.count >= offset + 3 else { throw PSStreamError.protocolViolation("Takion video packet is truncated.") }
                offset += 3
            }
        } else {
            offset += 1
            if offset < bytes.count {
                offset += 1 // v12 haptics flag
            }
        }
        guard offset <= bytes.count else { throw PSStreamError.protocolViolation("Takion AV packet is truncated.") }
        let data = packet.subdata(in: offset..<bytes.count)
        return PSTakionAVPacket(
            isVideo: isVideo,
            isHaptics: isHaptics,
            usesNaluInfoStructs: usesNaluInfo,
            packetIndex: packetIndex,
            frameIndex: frameIndex,
            unitIndex: unitIndex,
            unitsInFrameTotal: total,
            unitsInFrameFEC: fec,
            codec: codec,
            keyPos: keyPos,
            adaptiveStreamIndex: isVideo ? adaptive : 0,
            data: data
        )
    }

    private func sendDataAck(seqNum: UInt32) throws {
        try sendLock.withLock {
            // Matches Chiaki: key position advances by the 29-byte ACK packet size.
            let keyPos = advanceKeyPosition(dataSize: 29)
            var packet = Data([PacketType.control.rawValue])
            packet.append(makeMessageHeader(tag: tagRemote, keyPos: keyPos, chunkType: .dataAck, chunkFlags: 0, payloadSize: 12))
            packet.append(seqNum.bigEndianBytes)
            packet.append(Self.aRWND.bigEndianBytes)
            packet.append(UInt16(0).bigEndianBytes)
            packet.append(UInt16(0).bigEndianBytes)
            if let localCrypt {
                let mac = computePacketMAC(packet, keyPos: keyPos, crypt: localCrypt, maskingKeyPosition: true)
                packet.replaceSubrange(5..<9, with: mac)
            }
            try sendRaw(packet)
        }
    }

    private func advanceKeyPosition(dataSize: Int) -> UInt64 {
        guard localCrypt != nil else { return 0 }
        let current = keyPositionLocal
        // Chiaki advances by size + size % 16 (not the usual block rounding).
        let padded = UInt64(dataSize + dataSize % PSGKCrypt.blockSize)
        keyPositionLocal = current &+ padded
        return current
    }

    private func makeDataHeader(channel: UInt16, continuation: Bool) -> Data {
        var header = Data()
        header.append(seqNumLocal.bigEndianBytes)
        seqNumLocal = seqNumLocal &+ 1
        header.append(channel.bigEndianBytes)
        header.append(UInt16(0).bigEndianBytes)
        if !continuation {
            header.append(0) // data type: protobuf
        }
        return header
    }

    private func makeMessageHeader(tag: UInt32, keyPos: UInt64, chunkType: ChunkType, chunkFlags: UInt8, payloadSize: Int) -> Data {
        var header = Data()
        header.append(tag.bigEndianBytes)
        header.append(Data(count: 4)) // GMAC
        header.append(UInt32(truncatingIfNeeded: keyPos).bigEndianBytes)
        header.append(chunkType.rawValue)
        header.append(chunkFlags)
        header.append(UInt16(payloadSize + 4).bigEndianBytes)
        return header
    }

    private func computePacketMAC(_ packet: Data, keyPos: UInt64, crypt: PSGKCrypt, maskingKeyPosition: Bool) -> Data {
        var bytes = [UInt8](packet)
        let baseType = bytes.first.map { $0 & 0x0f } ?? 0xff
        let macOffset: Int
        let keyPosOffset: Int
        let shouldMaskKeyPos: Bool
        switch baseType {
        case PacketType.control.rawValue:
            macOffset = 5; keyPosOffset = 9; shouldMaskKeyPos = true
        case PacketType.video.rawValue, PacketType.audio.rawValue:
            macOffset = 10; keyPosOffset = 14; shouldMaskKeyPos = false
        case PacketType.congestion.rawValue:
            macOffset = 7; keyPosOffset = 11; shouldMaskKeyPos = true
        default:
            macOffset = 5; keyPosOffset = 9; shouldMaskKeyPos = true
        }
        guard bytes.count >= max(macOffset + 4, keyPosOffset + 4) else { return Data(count: PSGKCrypt.gmacSize) }
        let originalKeyPos = shouldMaskKeyPos ? Array(bytes[keyPosOffset..<(keyPosOffset + 4)]) : []
        bytes.replaceSubrange(macOffset..<(macOffset + 4), with: [0, 0, 0, 0])
        if shouldMaskKeyPos {
            bytes.replaceSubrange(keyPosOffset..<(keyPosOffset + 4), with: [0, 0, 0, 0])
        }
        let mac = crypt.gmac(keyPosition: keyPos, data: Data(bytes))
        if shouldMaskKeyPos {
            bytes.replaceSubrange(keyPosOffset..<(keyPosOffset + 4), with: originalKeyPos)
        }
        return mac
    }

    private func sendRaw(_ data: Data) throws {
        guard !closed else { throw PSStreamError.connectionFailed("The Takion connection is closed.") }
        let sent = data.withUnsafeBytes { raw in
            Darwin.send(fd, raw.baseAddress, data.count, 0)
        }
        guard sent == data.count else {
            throw PSStreamError.connectionFailed("Could not send the Takion packet.")
        }
    }

    private func receiveRaw(timeoutMilliseconds: Int) throws -> Data? {
        do {
            try PSSocket.wait(fd, events: Int16(POLLIN), timeoutMilliseconds: timeoutMilliseconds)
        } catch PSSocketError.timeout {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: 2048)
        let count = buffer.withUnsafeMutableBytes { raw in
            Darwin.recv(fd, raw.baseAddress, raw.count, 0)
        }
        guard count > 0 else {
            if count == 0 { throw PSStreamError.connectionFailed("The Takion socket closed.") }
            if errno == EAGAIN || errno == EWOULDBLOCK { return nil }
            throw PSStreamError.connectionFailed("Could not receive the Takion packet (errno \(errno)).")
        }
        return Data(buffer.prefix(count))
    }

    private func readUInt32BE(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
    }

    private func readUInt16BE(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        (UInt16(bytes[offset]) << 8) | UInt16(bytes[offset + 1])
    }
}

private extension Data {
    mutating func appendBigEndian(_ value: UInt32) {
        append(value.bigEndianBytes)
    }

    mutating func appendBigEndian(_ value: UInt16) {
        append(value.bigEndianBytes)
    }
}

private extension UInt32 {
    var bigEndianBytes: Data {
        var value = self.bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
}

private extension UInt16 {
    var bigEndianBytes: Data {
        var value = self.bigEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
}