import Foundation

/// Conceals missing Opus audio frames using the last successfully decoded frame.
///
/// KipDeck stays free of a bundled libopus (and AudioToolbox's Opus converter has
/// no public packet-loss-concealment entry point), so packet loss is concealed in
/// PCM instead of dropping straight to hard silence: the last good frame is
/// repeated with a short cross-fade and progressive attenuation over several
/// consecutive losses, then fades to zero.
final class PSAudioPacketLossConcealer: @unchecked Sendable {
    /// Per-frame gain for the 1st, 2nd, ... consecutive missing frame.
    static let frameGains: [Double] = [0.85, 0.65, 0.46, 0.30, 0.18, 0.09]

    private let lock = NSLock()
    private var lastFrame: Data?
    private var lastOutputSamples: [Int16] = []
    private var channelCount = 0
    private var consecutiveLosses = 0

    func reset() {
        lock.withLock {
            lastFrame = nil
            lastOutputSamples = []
            channelCount = 0
            consecutiveLosses = 0
        }
    }

    /// Stores a decoded frame as the reference for subsequent concealment.
    func store(_ pcm: Data, channels: Int) {
        guard channels > 0, pcm.count >= channels * 2 else { return }
        let usableCount = (pcm.count / (channels * 2)) * (channels * 2)
        let frame = pcm.prefix(usableCount)
        var tail = [Int16](repeating: 0, count: channels)
        frame.withUnsafeBytes { raw in
            let sampleCount = usableCount / 2
            let lastFrameOffset = (sampleCount - channels) * 2
            for channel in 0..<channels {
                let offset = lastFrameOffset + channel * 2
                tail[channel] = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))
            }
        }
        lock.withLock {
            lastFrame = Data(frame)
            lastOutputSamples = tail
            channelCount = channels
            consecutiveLosses = 0
        }
    }

    /// Returns a concealed PCM frame of exactly `byteCount` bytes.
    func conceal(byteCount: Int, channels: Int) -> Data {
        lock.withLock {
            consecutiveLosses += 1
            guard byteCount > 0, channels > 0, byteCount % (channels * 2) == 0 else {
                return Data(count: max(0, byteCount))
            }
            let lossIndex = consecutiveLosses - 1
            guard lossIndex < Self.frameGains.count,
                  let lastFrame,
                  lastFrame.count == byteCount,
                  channelCount == channels
            else {
                lastOutputSamples = [Int16](repeating: 0, count: channels)
                return Data(count: byteCount)
            }

            let gain = Self.frameGains[lossIndex]
            let frameCount = byteCount / (channels * 2)
            // Cross-fade from the previous frame's final samples over about 1 ms
            // so the repeated waveform does not start with an abrupt step.
            let fadeSamples = min(frameCount, 48)
            var output = [UInt8](repeating: 0, count: byteCount)
            let fallbackTail = lastOutputSamples
            var newTail = fallbackTail
            lastFrame.withUnsafeBytes { raw in
                for frame in 0..<frameCount {
                    let weight = frame < fadeSamples ? Double(frame) / Double(fadeSamples) : 1.0
                    for channel in 0..<channels {
                        let sourceOffset = (frame * channels + channel) * 2
                        let source = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: sourceOffset, as: Int16.self))
                        let target = Int32((Double(source) * gain).rounded())
                        let blended = Int32(Double(fallbackTail[channel]) * (1 - weight) + Double(target) * weight)
                        let sample = Int16(clamping: blended)
                        newTail[channel] = sample
                        let outputOffset = sourceOffset
                        let little = sample.littleEndian
                        withUnsafeBytes(of: little) { bytes in
                            output[outputOffset] = bytes[0]
                            output[outputOffset + 1] = bytes[1]
                        }
                    }
                }
            }
            lastOutputSamples = newTail
            return Data(output)
        }
    }
}