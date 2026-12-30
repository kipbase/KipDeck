import CoreMedia
import Foundation
import Testing
@testable import PSKit

private final class AudioSinkStub: PSAudioFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [PSAudioFrame] = []

    func receive(_ frame: PSAudioFrame) {
        lock.withLock { frames.append(frame) }
    }

    var captured: [PSAudioFrame] {
        lock.withLock { frames }
    }
}

private final class PassthroughAudioDecoder: PSAudioDecoding {
    func decode(_ packet: Data) -> Data? {
        packet
    }
}

struct PSAudioTests {
    private func header(frameSize: UInt32 = 1) -> PSAudioHeader {
        PSAudioHeader(channels: 2, bits: 16, rate: 48_000, frameSize: frameSize, unknown: 1)
    }

    private func makeAudioPacket(
        frameIndex: UInt16,
        units: [Data],
        sourceCount: Int,
        fecCount: Int
    ) -> PSTakionAVPacket {
        let unitSize = units.first?.count ?? 0
        let data = units.reduce(into: Data()) { $0.append($1) }
        return PSTakionAVPacket(
            isVideo: false,
            isHaptics: false,
            usesNaluInfoStructs: false,
            packetIndex: 0,
            frameIndex: frameIndex,
            unitIndex: 0,
            unitsInFrameTotal: UInt16(units.count),
            unitsInFrameFEC: (UInt16(unitSize) << 8)
                | UInt16(sourceCount & 0x0f)
                | UInt16((fecCount & 0x0f) << 4),
            codec: 5,
            keyPos: 0,
            adaptiveStreamIndex: 0,
            data: data
        )
    }

    private func sourcePacket(frameIndex: UInt16, value: UInt8) -> PSTakionAVPacket {
        let unit = Data([value, value, value, value])
        return makeAudioPacket(frameIndex: frameIndex, units: [unit], sourceCount: 1, fecCount: 0)
    }

    @Test func parsesAudioHeaderAndRejectsInvalidData() throws {
        let raw = Data([2, 16, 0x00, 0x00, 0xBB, 0x80, 0x00, 0x00, 0x01, 0xE0, 0x00, 0x00, 0x00, 0x01])
        let parsed = try #require(PSAudioHeader(data: raw))
        #expect(parsed.channels == 2)
        #expect(parsed.bits == 16)
        #expect(parsed.rate == 48_000)
        #expect(parsed.frameSize == 480)
        #expect(parsed.unknown == 1)

        #expect(PSAudioHeader(data: Data(repeating: 0, count: 10)) == nil)
        #expect(PSAudioHeader(data: Data([0, 16, 0, 0, 0xBB, 0x80, 0, 0, 1, 0xE0, 0, 0, 0, 1])) == nil)
        #expect(PSAudioHeader(data: Data([2, 8, 0, 0, 0xBB, 0x80, 0, 0, 1, 0xE0, 0, 0, 0, 1])) == nil)
    }

    @Test func opusDecoderProducesNonEmptyPCM() throws {
        // Two valid Opus packets generated for this test (48 kHz stereo, 10 ms frames).
        let packet0 = try #require(Data(base64Encoded: "9HT6jwQUhsSIK5uYX2lXmI2vMrRwlV1rf26idpAXF4dfo5tFQ/hpJ0wFyHPFHdXvNgJ79LzXJ0Y2IMH0Vw1pspm28ZrogeNAZDphdhgzEU68qrLYBaWDzeZx5oL6GfRRb5bSU8PrkhNKSPpABbp6eiD7REkTSeDF1Dlj7Q+V1DluNtnadSWoMzO0Q59Px280Q59G90jeqRKIOg6gcjquCfzIrvC/zLyS0WCzXW36Q+w8xbPDt5kRYZAJN3rLiRQX3isreaFz6JeKjWZT6Zq1MA1d2/9gG0tidv+lD6X1/w=="))
        let packet1 = try #require(Data(base64Encoded: "9K1Wyl2XFYIfeppfS6AbA1vwMldu0yDhlVJsIsH8ZRCH/We0Ov8MYXvTbdsQycZWhvmWD0mQw0Fgf4pvbDcFWrWkr7kcpLiG9gHoTtzhFfZZcuHoNvNAjbCy5a9jHRqFRkwJZx5PpltgQF0AAv/h54ANzMQl7g=="))
        let decoder = try #require(PSOpusDecoder(header: header(frameSize: 480)))

        let first = try #require(decoder.decode(packet0))
        let second = try #require(decoder.decode(packet1))

        #expect(!first.isEmpty)
        #expect(first.count % 4 == 0)
        #expect(first.contains { $0 != 0 })
        #expect(second.count == 480 * 4)
        #expect(second.contains { $0 != 0 })
    }

    @Test func receiverOrdersFramesThroughJitterBuffer() {
        let sink = AudioSinkStub()
        let receiver = PSAudioReceiver(header: header(), sink: sink, decoder: PassthroughAudioDecoder())

        receiver.handle(sourcePacket(frameIndex: 1, value: 1))
        receiver.handle(sourcePacket(frameIndex: 0, value: 0))
        receiver.handle(sourcePacket(frameIndex: 2, value: 2))
        #expect(sink.captured.compactMap { $0.pcm.first } == [0, 1, 2])

        receiver.handle(sourcePacket(frameIndex: 3, value: 3))
        #expect(sink.captured.compactMap { $0.pcm.first } == [0, 1, 2, 3])
        #expect(sink.captured.allSatisfy { $0.channelCount == 2 && $0.sampleRate == 48_000 })
    }

    @Test func receiverRecoversOlderFrameFromFECUnit() {
        let sink = AudioSinkStub()
        let receiver = PSAudioReceiver(header: header(), sink: sink, decoder: PassthroughAudioDecoder())

        let source5 = Data([5, 5, 5, 5])
        let fec4 = Data([4, 4, 4, 4])
        let packet5 = makeAudioPacket(frameIndex: 5, units: [source5, fec4], sourceCount: 1, fecCount: 1)
        receiver.handle(packet5)
        receiver.handle(sourcePacket(frameIndex: 6, value: 6))

        let frames = sink.captured
        #expect(frames.count == 3)
        #expect(frames.map { $0.pcm.first } == [4, 5, 6])
    }

    @Test func receiverConcealsMissingFrameInsteadOfSilence() {
        let sink = AudioSinkStub()
        let receiver = PSAudioReceiver(header: header(), sink: sink, decoder: PassthroughAudioDecoder())

        receiver.handle(sourcePacket(frameIndex: 0, value: 10))
        receiver.handle(sourcePacket(frameIndex: 1, value: 11))
        receiver.handle(sourcePacket(frameIndex: 2, value: 12))
        receiver.handle(sourcePacket(frameIndex: 4, value: 14))

        let frames = sink.captured
        #expect(frames.map { $0.pcm.first } == [10, 11, 12, frames[3].pcm.first, 14])
        #expect(frames[3].pcm.count == 4)
        #expect(frames[3].pcm != Data(count: 4))
        #expect(frames[3].duration == CMTime(value: 1, timescale: 48_000))
    }

    @Test func packetLossConcealerFadesRepeatedLossesToSilence() {
        let concealer = PSAudioPacketLossConcealer()
        let frame = Data(repeating: 0x10, count: 8)
        concealer.store(frame, channels: 2)

        let first = concealer.conceal(byteCount: 8, channels: 2)
        #expect(first != Data(count: 8))
        var last = first
        for _ in 0..<6 {
            last = concealer.conceal(byteCount: 8, channels: 2)
        }
        #expect(last == Data(count: 8))
    }

    @Test func dualSenseHapticsResamplerUpsamplesToQuadrophonic48k() {
        var resampler = PSDualSenseHapticsResampler()
        var stereo = Data()
        for index in 0..<30 {
            var left = Int16(1000 + index * 10).littleEndian
            var right = Int16(-1000 - index * 10).littleEndian
            withUnsafeBytes(of: &left) { stereo.append(contentsOf: $0) }
            withUnsafeBytes(of: &right) { stereo.append(contentsOf: $0) }
        }

        let output = resampler.process(stereoPCM: stereo)
        #expect(output.count > 0)
        #expect(output.count % MemoryLayout<Int16>.size == 0)
        #expect(output.count % 8 == 0) // 4-channel Int16 frames

        let samples: [Int16] = output.withUnsafeBytes { raw in
            (0..<(output.count / 2)).map {
                Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))
            }
        }
        #expect(samples[0] == 0)
        #expect(samples[1] == 0)
        #expect(samples[2] == 1000)
        #expect(samples[3] == -1000)
        #expect(samples.count / 4 >= 460)
        for frame in 0..<(samples.count / 4) {
            #expect(samples[frame * 4] == 0)
            #expect(samples[frame * 4 + 1] == 0)
        }
    }
}