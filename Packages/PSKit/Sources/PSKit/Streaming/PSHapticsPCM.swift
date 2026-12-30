import Foundation

/// Converts PS5 raw haptics PCM (Takion audio channel 0x02) into the layout
/// expected by a wired DualSense's USB audio interface.
///
/// PS5 haptics frames carry 3000 Hz interleaved stereo signed 16-bit PCM (30
/// samples per channel in each 10 ms frame). On macOS the wired DualSense exposes
/// a 4-channel CoreAudio output device; channels 2 and 3 drive the left/right
/// haptic actuators while channels 0 and 1 are silent. This resampler linearly
/// upsamples the stereo haptics stream to 48 kHz and interleaves it as
/// `[0, 0, left, right]`.
public struct PSDualSenseHapticsResampler: Sendable {
    public let inputSampleRate: Double
    public let outputSampleRate: Double

    private var previousLeft = 0.0
    private var previousRight = 0.0
    private var hasPrevious = false
    private var phase = 0.0

    public init(inputSampleRate: Double = 3_000, outputSampleRate: Double = 48_000) {
        self.inputSampleRate = max(1, inputSampleRate)
        self.outputSampleRate = max(1, outputSampleRate)
    }

    public mutating func reset() {
        previousLeft = 0
        previousRight = 0
        hasPrevious = false
        phase = 0
    }

    /// Feeds one raw haptics frame and returns interleaved 4-channel Int16 LE PCM.
    public mutating func process(stereoPCM data: Data) -> Data {
        let pairCount = data.count / 4
        guard pairCount > 0 else { return Data() }

        let ratio = inputSampleRate / outputSampleRate
        let estimatedFrames = pairCount * max(1, Int((outputSampleRate / inputSampleRate).rounded()))
        var output: [Int16] = []
        output.reserveCapacity(estimatedFrames * 4)

        func append(_ left: Double, _ right: Double) {
            output.append(0)
            output.append(0)
            output.append(Int16(clamping: Int(left.rounded())))
            output.append(Int16(clamping: Int(right.rounded())))
        }

        data.withUnsafeBytes { raw in
            for index in 0..<pairCount {
                let offset = index * 4
                let left = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)))
                let right = Double(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset + 2, as: Int16.self)))

                if !hasPrevious {
                    previousLeft = left
                    previousRight = right
                    hasPrevious = true
                    append(left, right)
                    phase = ratio
                    continue
                }

                while phase < 1 {
                    let interpolatedLeft = previousLeft + (left - previousLeft) * phase
                    let interpolatedRight = previousRight + (right - previousRight) * phase
                    append(interpolatedLeft, interpolatedRight)
                    phase += ratio
                }
                phase -= 1
                previousLeft = left
                previousRight = right
            }
        }

        return output.withUnsafeBytes { Data($0) }
    }
}