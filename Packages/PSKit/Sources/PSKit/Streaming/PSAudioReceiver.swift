import Foundation
import CoreMedia

/// Receives PS5 Opus audio packets, applies Chiaki's audio jitter buffer and
/// redundant ("FEC") unit handling, decodes to PCM, and forwards frames to a sink.
final class PSAudioReceiver: @unchecked Sendable {
    static let jitterBufferSize = 8
    /// Two 10 ms frames (20 ms) is enough for a LAN and keeps audio/video
    /// latency lower than Chiaki's conservative 3-frame prefill.
    static let jitterPrefillCount = 2

    private struct Slot {
        var occupied = false
        var frameIndex: UInt16 = 0
        var data: Data?
    }

    private let header: PSAudioHeader
    private let decoder: any PSAudioDecoding
    private let sink: any PSAudioFrameSink
    private let onConcealed: (@Sendable () -> Void)?
    private let lock = NSLock()
    private let concealer = PSAudioPacketLossConcealer()

    private var slots = [Slot](repeating: Slot(), count: PSAudioReceiver.jitterBufferSize)
    private var slotCount = 0
    private var frameIndexPrev: UInt16 = 0
    private var nextFrameIndex: UInt16 = 0
    private var nextFrameIndexValid = false
    private var playbackStarted = false
    private var frameIndexStartup = true

    init(
        header: PSAudioHeader,
        sink: any PSAudioFrameSink,
        decoder: (any PSAudioDecoding)? = nil,
        onConcealed: (@Sendable () -> Void)? = nil
    ) {
        self.header = header
        self.sink = sink
        self.onConcealed = onConcealed
        if let decoder {
            self.decoder = decoder
        } else {
            self.decoder = PSOpusDecoder(header: header) ?? PSOpusSilentDecoder(header: header)
        }
    }

    func handle(_ packet: PSTakionAVPacket) {
        guard !packet.isHaptics, packet.codec == 5 else { return }
        let unitSize = Int((packet.unitsInFrameFEC >> 8) & 0xff)
        let sourceCount = Int(packet.unitsInFrameFEC & 0x0f)
        let fecCount = Int((packet.unitsInFrameFEC >> 4) & 0x0f)
        let totalCount = Int(packet.unitsInFrameTotal)
        guard unitSize > 0, sourceCount > 0, totalCount > 0,
              sourceCount + fecCount == totalCount,
              packet.data.count == unitSize * totalCount
        else { return }

        if packet.frameIndex > UInt16(1 << 15) {
            lock.withLock { frameIndexStartup = false }
        }

        for i in 0..<totalCount {
            let frameIndex: UInt16
            if i < sourceCount {
                frameIndex = packet.frameIndex &+ UInt16(truncatingIfNeeded: i)
            } else {
                let fecIndex = i - sourceCount
                let skip = lock.withLock {
                    frameIndexStartup && Int(packet.frameIndex) + fecIndex < fecCount + 1
                }
                if skip { continue }
                frameIndex = packet.frameIndex &- UInt16(truncatingIfNeeded: fecCount) &+ UInt16(truncatingIfNeeded: fecIndex)
            }
            let start = i * unitSize
            let unit = packet.data.subdata(in: start..<(start + unitSize))
            processFrame(frameIndex: frameIndex, data: unit)
        }
    }

    private func processFrame(frameIndex: UInt16, data: Data) {
        var pendingData: Data? = data
        while true {
            var delivery: (isReal: Bool, data: Data?, frameIndex: UInt16)?

            lock.lock()
            if let input = pendingData {
                if nextFrameIndexValid && Self.isOlder(frameIndex, than: nextFrameIndex) {
                    lock.unlock()
                    return
                }
                guard storeLocked(frameIndex: frameIndex, data: input) else {
                    lock.unlock()
                    return
                }
                pendingData = nil
            }

            if !playbackStarted && slotCount >= Self.jitterPrefillCount {
                if let oldest = oldestSlotLocked() {
                    nextFrameIndex = slots[oldest].frameIndex
                    nextFrameIndexValid = true
                    playbackStarted = true
                }
            }

            if playbackStarted && nextFrameIndexValid {
                if let slot = slotLocked(for: nextFrameIndex) {
                    let frame = slots[slot]
                    slots[slot] = Slot()
                    slotCount -= 1
                    frameIndexPrev = nextFrameIndex
                    nextFrameIndex = nextFrameIndex &+ 1
                    delivery = (true, frame.data, frame.frameIndex)
                } else if slotCount > 0,
                          let oldest = oldestSlotLocked(),
                          let newest = newestSlotLocked() {
                    let hasNewerFrame = Self.isNewer(slots[oldest].frameIndex, than: nextFrameIndex)
                    var conceal = false
                    if hasNewerFrame {
                        if slotCount >= 3 {
                            let requiredLookahead = nextFrameIndex &+ UInt16(Self.jitterPrefillCount)
                            conceal = Self.isNewer(slots[newest].frameIndex, than: requiredLookahead &- 1)
                        } else {
                            conceal = true
                        }
                    }
                    if conceal {
                        let missing = nextFrameIndex
                        frameIndexPrev = nextFrameIndex
                        nextFrameIndex = nextFrameIndex &+ 1
                        delivery = (false, nil, missing)
                    }
                }
            }
            lock.unlock()

            guard let delivery else { return }
            emit(delivery)
        }
    }

    private func emit(_ delivery: (isReal: Bool, data: Data?, frameIndex: UInt16)) {
        let channels = Int(header.channels)
        let rate = Int32(clamping: header.rate)
        let bytesPerFrame = channels * 2
        let silenceSize = Int(header.frameSize) * bytesPerFrame

        let pcm: Data
        if delivery.isReal, let encoded = delivery.data, let decoded = decoder.decode(encoded), !decoded.isEmpty {
            pcm = decoded
            concealer.store(decoded, channels: channels)
        } else {
            pcm = concealer.conceal(byteCount: silenceSize, channels: channels)
            onConcealed?()
        }
        let frames = pcm.count / max(1, bytesPerFrame)
        let pts = CMTime(
            value: Int64(delivery.frameIndex) * Int64(header.frameSize),
            timescale: rate
        )
        let duration = CMTime(value: Int64(frames), timescale: rate)
        sink.receive(PSAudioFrame(
            pcm: pcm,
            sampleRate: Double(header.rate),
            channelCount: channels,
            presentationTime: pts,
            duration: duration
        ))
    }

    // MARK: - Jitter buffer (under lock)

    private func storeLocked(frameIndex: UInt16, data: Data) -> Bool {
        if slotLocked(for: frameIndex) != nil {
            return false // duplicate
        }
        var freeSlot: Int?
        for i in 0..<slots.count where !slots[i].occupied {
            freeSlot = i
            break
        }
        if let freeSlot {
            slots[freeSlot] = Slot(occupied: true, frameIndex: frameIndex, data: data)
            slotCount += 1
            return true
        }
        guard let newest = newestSlotLocked() else { return false }
        guard Self.isOlder(frameIndex, than: slots[newest].frameIndex) else { return false }
        slots[newest] = Slot()
        slotCount -= 1
        slots[newest] = Slot(occupied: true, frameIndex: frameIndex, data: data)
        slotCount += 1
        return true
    }

    private func slotLocked(for frameIndex: UInt16) -> Int? {
        for i in 0..<slots.count where slots[i].occupied && slots[i].frameIndex == frameIndex {
            return i
        }
        return nil
    }

    private func oldestSlotLocked() -> Int? {
        var oldest: Int?
        for i in 0..<slots.count where slots[i].occupied {
            if let current = oldest {
                if Self.isOlder(slots[i].frameIndex, than: slots[current].frameIndex) {
                    oldest = i
                }
            } else {
                oldest = i
            }
        }
        return oldest
    }

    private func newestSlotLocked() -> Int? {
        var newest: Int?
        for i in 0..<slots.count where slots[i].occupied {
            if let current = newest {
                if Self.isNewer(slots[i].frameIndex, than: slots[current].frameIndex) {
                    newest = i
                }
            } else {
                newest = i
            }
        }
        return newest
    }

    private static func isOlder(_ lhs: UInt16, than rhs: UInt16) -> Bool {
        Int16(bitPattern: lhs &- rhs) < 0
    }

    private static func isNewer(_ lhs: UInt16, than rhs: UInt16) -> Bool {
        Int16(bitPattern: lhs &- rhs) > 0
    }
}

/// Fallback if AudioToolbox cannot initialize the Opus converter: keeps the
/// audio timeline alive with silence instead of crashing the stream.
private final class PSOpusSilentDecoder: PSAudioDecoding {
    private let header: PSAudioHeader

    init(header: PSAudioHeader) {
        self.header = header
    }

    func decode(_ packet: Data) -> Data? {
        Data(count: Int(header.frameSize) * Int(header.channels) * 2)
    }
}