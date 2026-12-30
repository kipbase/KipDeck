import Foundation
import Testing
@testable import PSKit

private final class HapticsSinkStub: PSHapticsFrameSink, @unchecked Sendable {
    private let lock = NSLock()
    private var frames: [PSHapticsFrame] = []

    func receive(_ frame: PSHapticsFrame) {
        lock.withLock { frames.append(frame) }
    }

    var captured: [PSHapticsFrame] {
        lock.withLock { frames }
    }
}

struct PSHapticsReceiverTests {
    private func makePacket(frameIndex: UInt16, data: Data, unitSize: UInt8 = 4) -> PSTakionAVPacket {
        PSTakionAVPacket(
            isVideo: false,
            isHaptics: true,
            usesNaluInfoStructs: false,
            packetIndex: 0,
            frameIndex: frameIndex,
            unitIndex: 0,
            unitsInFrameTotal: 1,
            unitsInFrameFEC: UInt16(unitSize) << 8 | 1,
            codec: 5,
            keyPos: 0,
            adaptiveStreamIndex: 0,
            data: data
        )
    }

    @Test func deliversNewHapticsFramesAndDropsDuplicates() {
        let sink = HapticsSinkStub()
        let receiver = PSHapticsReceiver(sink: sink)

        let first = Data([0x01, 0x00, 0x02, 0x00])
        let second = Data([0x03, 0x00, 0x04, 0x00])

        receiver.handle(makePacket(frameIndex: 10, data: first))
        receiver.handle(makePacket(frameIndex: 10, data: first))
        receiver.handle(makePacket(frameIndex: 11, data: second))

        let frames = sink.captured
        #expect(frames.count == 2)
        #expect(frames[0].frameIndex == 10)
        #expect(frames[0].data == first)
        #expect(frames[1].frameIndex == 11)
        #expect(frames[1].data == second)
    }

    @Test func ignoresNonHapticsAndMalformedPackets() {
        let sink = HapticsSinkStub()
        let receiver = PSHapticsReceiver(sink: sink)

        let wrongSize = PSTakionAVPacket(
            isVideo: false,
            isHaptics: true,
            usesNaluInfoStructs: false,
            packetIndex: 0,
            frameIndex: 1,
            unitIndex: 0,
            unitsInFrameTotal: 1,
            unitsInFrameFEC: UInt16(4) << 8 | 1,
            codec: 5,
            keyPos: 0,
            adaptiveStreamIndex: 0,
            data: Data([0x01, 0x02])
        )
        receiver.handle(wrongSize)

        #expect(sink.captured.isEmpty)
    }
}
