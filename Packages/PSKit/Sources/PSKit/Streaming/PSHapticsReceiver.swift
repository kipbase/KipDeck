import Foundation

/// Extracts source units from PS5 haptics packets that share the audio stream.
/// Haptics payloads are already raw interleaved stereo Int16 samples, so no
/// codec is needed; duplicate and out-of-order frames are dropped.
final class PSHapticsReceiver: @unchecked Sendable {
    private let sink: PSHapticsFrameSink
    private let lock = NSLock()
    private var lastFrameIndex: UInt16 = 0
    private var hasFrame = false
    private var frameIndexStartup = true

    init(sink: PSHapticsFrameSink) {
        self.sink = sink
    }

    func handle(_ packet: PSTakionAVPacket) {
        guard packet.isHaptics, packet.codec == 5 else { return }

        let unitSize = Int((packet.unitsInFrameFEC >> 8) & 0xff)
        let sourceCount = Int(packet.unitsInFrameFEC & 0x0f)
        let fecCount = Int((packet.unitsInFrameFEC >> 4) & 0x0f)
        let totalCount = Int(packet.unitsInFrameTotal)

        guard unitSize > 0, sourceCount > 0, totalCount > 0,
              sourceCount + fecCount == totalCount,
              packet.data.count == unitSize * totalCount else { return }

        var frames: [PSHapticsFrame] = []
        lock.lock()
        if packet.frameIndex > UInt16(1 << 15) {
            frameIndexStartup = false
        }
        for i in 0..<totalCount {
            let frameIndex: UInt16
            if i < sourceCount {
                frameIndex = packet.frameIndex &+ UInt16(truncatingIfNeeded: i)
            } else {
                let fecIndex = i - sourceCount
                if frameIndexStartup && Int(packet.frameIndex) + fecIndex < fecCount + 1 {
                    continue
                }
                frameIndex = packet.frameIndex &- UInt16(truncatingIfNeeded: fecCount) &+ UInt16(truncatingIfNeeded: fecIndex)
            }
            if hasFrame && !Self.isNewer(frameIndex, than: lastFrameIndex) {
                continue
            }
            let start = i * unitSize
            let data = packet.data.subdata(in: start..<(start + unitSize))
            lastFrameIndex = frameIndex
            hasFrame = true
            frames.append(PSHapticsFrame(frameIndex: frameIndex, data: data))
        }
        lock.unlock()

        for frame in frames {
            sink.receive(frame)
        }
    }

    private static func isNewer(_ lhs: UInt16, than rhs: UInt16) -> Bool {
        Int16(bitPattern: lhs &- rhs) > 0
    }
}
