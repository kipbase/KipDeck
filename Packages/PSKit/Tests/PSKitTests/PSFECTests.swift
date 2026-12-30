import Foundation
import Testing
@testable import PSKit

private func fecPacket(
    frame: UInt16,
    unit: UInt16,
    total: UInt16,
    fec: UInt16,
    packetIndex: UInt16 = 0,
    data: Data
) -> PSTakionAVPacket {
    PSTakionAVPacket(
        isVideo: true,
        isHaptics: false,
        usesNaluInfoStructs: false,
        packetIndex: packetIndex,
        frameIndex: frame,
        unitIndex: unit,
        unitsInFrameTotal: total,
        unitsInFrameFEC: fec,
        codec: 0,
        keyPos: 0,
        adaptiveStreamIndex: 0,
        data: data
    )
}

/// Builds units the way PS5 sends them: each source wire unit starts with a
/// 2-byte big-endian padding count, followed by the NAL payload. The padded
/// unit is used for FEC parity generation.
private func makeFECFrame(
    frame: UInt16,
    bodies: [Data],
    m: Int,
    unitSize: Int
) -> (packets: [PSTakionAVPacket], body: Data) {
    let k = bodies.count
    var paddedSources: [[UInt8]] = []
    var packets: [PSTakionAVPacket] = []
    let total = UInt16(k + m)
    for (index, body) in bodies.enumerated() {
        let wireLength = 2 + body.count
        let padding = unitSize - wireLength
        precondition(padding >= 0)
        var padded = [UInt8](repeating: 0, count: unitSize)
        padded[0] = UInt8((padding >> 8) & 0xff)
        padded[1] = UInt8(padding & 0xff)
        for (offset, byte) in body.enumerated() {
            padded[2 + offset] = byte
        }
        paddedSources.append(padded)

        var wire = Data([padded[0], padded[1]])
        wire.append(body)
        packets.append(fecPacket(
            frame: frame,
            unit: UInt16(index),
            total: total,
            fec: UInt16(m),
            packetIndex: UInt16(index),
            data: wire
        ))
    }

    let parity = PSFEC.encode(sourceUnits: paddedSources, m: m, unitSize: unitSize)
    for (offset, unit) in parity.enumerated() {
        packets.append(fecPacket(
            frame: frame,
            unit: UInt16(k + offset),
            total: total,
            fec: UInt16(m),
            packetIndex: UInt16(k + offset),
            data: Data(unit)
        ))
    }
    return (packets, bodies.reduce(into: Data()) { $0.append($1) })
}

private func makeStreamInfo(header: Data) -> PSTakionStreamInfo {
    PSTakionStreamInfo(
        resolutions: [PSTakionStreamInfo.Resolution(width: 1920, height: 1080, videoHeader: header)],
        audioHeader: Data(repeating: 0, count: 14)
    )
}

@Test func fecRecoversMissingSourceUnits() {
    let bodies = [
        Data([0x65, 0x01, 0x02, 0x03, 0x04]),
        Data([0x65, 0x11, 0x12, 0x13]),
        Data([0x65, 0x21, 0x22]),
        Data([0x65, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36]),
    ]
    let built = makeFECFrame(frame: 1, bodies: bodies, m: 2, unitSize: 16)
    let assembler = PSVideoFrameAssembler(streamInfo: makeStreamInfo(header: Data([0, 0, 0, 1, 0x67, 0x64])))

    // Drop source unit 1; parity units 4 and 5 arrive normally.
    var frames: [PSVideoFrameAssembler.Frame] = []
    var corruptCount = 0
    var fecFailed = false
    for (index, packet) in built.packets.enumerated() where index != 1 {
        for event in assembler.put(packet) {
            switch event {
            case .frame(let frame): frames.append(frame)
            case .corruptFrames: corruptCount += 1
            case .fecFailed: fecFailed = true
            case .profileChanged: break
            }
        }
    }

    #expect(frames.count == 1)
    #expect(frames.first?.frameIndex == 1)
    #expect(frames.first?.data == built.body)
    #expect(corruptCount == 0)
    #expect(!fecFailed)
}

@Test func fecFailsWhenTooManyUnitsAreMissing() {
    let bodies = [Data([0x65, 0x01, 0x02]), Data([0x65, 0x11, 0x12])]
    let built = makeFECFrame(frame: 1, bodies: bodies, m: 1, unitSize: 12)
    let assembler = PSVideoFrameAssembler(streamInfo: makeStreamInfo(header: Data([0, 0, 0, 1, 0x67, 0x64])))

    var sawFECFailure = false
    var sawCorrupt = false
    for (index, packet) in built.packets.enumerated() where index != 0 && index != 2 {
        for event in assembler.put(packet) {
            if case .fecFailed = event { sawFECFailure = true }
            if case .corruptFrames = event { sawCorrupt = true }
        }
    }
    // Missing the final unit means the frame is flushed when the next frame starts.
    for event in assembler.put(fecPacket(frame: 2, unit: 0, total: 1, fec: 0, data: Data([0, 0, 0, 0, 0, 1, 0x41]))) {
        if case .fecFailed = event { sawFECFailure = true }
        if case .corruptFrames = event { sawCorrupt = true }
    }
    #expect(sawFECFailure)
    #expect(sawCorrupt)
}

@Test func assemblerReportsMissingFrameNumbers() {
    let header = Data([0, 0, 0, 1, 0x67, 0x64])
    let assembler = PSVideoFrameAssembler(streamInfo: makeStreamInfo(header: header))
    _ = assembler.put(fecPacket(frame: 1, unit: 0, total: 1, fec: 0, data: Data([0, 0, 0, 0, 0, 1, 0x65])))
    var gaps: [(UInt16, UInt16)] = []
    for event in assembler.put(fecPacket(frame: 3, unit: 0, total: 1, fec: 0, data: Data([0, 0, 0, 0, 0, 1, 0x41]))) {
        if case .corruptFrames(let start, let end) = event {
            gaps.append((start, end))
        }
    }
    #expect(gaps.count == 1)
    #expect(gaps.first?.0 == 2)
    #expect(gaps.first?.1 == 2)
}

@Test func frameProcessorReportsPacketStats() {
    let stats = PSPacketStats()
    let processor = PSFrameProcessor()
    let first = fecPacket(frame: 1, unit: 0, total: 5, fec: 2, data: Data([0, 0, 1, 2, 3]))
    #expect(processor.allocateFrame(for: first))
    _ = processor.putUnit(first)
    _ = processor.putUnit(fecPacket(frame: 1, unit: 1, total: 5, fec: 2, data: Data([0, 0, 4, 5, 6])))
    _ = processor.putUnit(fecPacket(frame: 1, unit: 3, total: 5, fec: 2, data: Data([1, 2, 3, 4, 5])))
    processor.reportPacketStats(into: stats)
    let taken = stats.take()
    #expect(taken.received == 3)
    #expect(taken.lost == 2)
    let second = stats.take()
    #expect(second.received == 0)
    #expect(second.lost == 0)
}

@Test func fecCodecRecoversThreeErasuresIncludingParity() {
    let k = 8
    let m = 3
    let unitSize = 24
    var sourceUnits: [[UInt8]] = []
    for i in 0..<k {
        sourceUnits.append((0..<unitSize).map { UInt8((i * 31 + $0 * 7) & 0xff) })
    }
    let parity = PSFEC.encode(sourceUnits: sourceUnits, m: m, unitSize: unitSize)

    let stride = ((unitSize + 15) / 16) * 16
    var buffer = [UInt8](repeating: 0, count: (k + m) * stride)
    for i in 0..<k {
        buffer.replaceSubrange(i * stride..<(i * stride + unitSize), with: sourceUnits[i])
    }
    for i in 0..<m {
        buffer.replaceSubrange((k + i) * stride..<((k + i) * stride + unitSize), with: parity[i])
    }
    // Erase source units 1, 6 and parity unit 9 (index k+1).
    let erasures = [1, 6, k + 1]
    for index in erasures {
        for b in 0..<unitSize { buffer[index * stride + b] = 0 }
    }
    #expect(PSFEC.decode(frameBuffer: &buffer, unitSize: unitSize, stride: stride, k: k, m: m, erasures: erasures))
    for i in 0..<k {
        let decoded = Array(buffer[i * stride..<(i * stride + unitSize)])
        #expect(decoded == sourceUnits[i])
    }
}

@Test func reorderQueueHandlesOutOfOrderAndWraparound() {
    let queue = PSReorderQueue<String>(sizeExponent: 4, begin: 65534)
    var dropped: [String] = []
    queue.push(65535, "b") { _, value in dropped.append(value) }
    queue.push(0, "c") { _, value in dropped.append(value) }
    queue.push(65534, "a") { _, value in dropped.append(value) }
    queue.push(65534, "dup") { _, value in dropped.append(value) }

    #expect(queue.pull()?.value == "a")
    #expect(queue.pull()?.value == "b")
    #expect(queue.pull()?.value == "c")
    #expect(queue.pull() == nil)
    #expect(dropped == ["dup"])
}
