import Foundation
import Testing
@testable import PSKit

private func makePacket(frame: UInt16, unit: UInt16, total: UInt16, fec: UInt16, body: Data) -> PSTakionAVPacket {
    // Source units carry a 2-byte buffer-size prefix used by FEC.
    var data = Data([0x00, 0x00])
    data.append(body)
    return PSTakionAVPacket(
        isVideo: true,
        usesNaluInfoStructs: false,
        packetIndex: 0,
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

private func makeStreamInfo(header: Data) -> PSTakionStreamInfo {
    PSTakionStreamInfo(
        resolutions: [PSTakionStreamInfo.Resolution(width: 1920, height: 1080, videoHeader: header)],
        audioHeader: Data(repeating: 0, count: 14)
    )
}

@Test func annexBSplitsAndConvertsToAVCC() {
    let annexB = Data([0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1F, 0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0x80])
    let nals = PSAnnexB.nalUnits(in: annexB)
    #expect(nals.count == 2)
    #expect(nals[0] == Data([0x67, 0x64, 0x00, 0x1F]))
    #expect(nals[1] == Data([0x68, 0xEE, 0x3C, 0x80]))

    let avcc = PSAnnexB.accessUnit(from: annexB)
    #expect(avcc.count == 4 + 4 + 4 + 4)
    #expect(Array(avcc.prefix(4)) == [0, 0, 0, 4])
    #expect(PSAnnexB.h264ParameterSets(from: annexB).sps.count == 1)
    #expect(PSAnnexB.h264ParameterSets(from: annexB).pps.count == 1)

    let idr = Data([0, 0, 0, 1, 0x65, 0x88, 0x84])
    #expect(PSAnnexB.isIDR(idr))
    #expect(!PSAnnexB.isIDR(annexB))
}

@Test func videoAssemblerRebuildsFrame() {
    let header = Data([0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1F, 0, 0, 0, 1, 0x68, 0xEE, 0x3C, 0x80])
    let assembler = PSVideoFrameAssembler(streamInfo: makeStreamInfo(header: header))

    let first = assembler.put(makePacket(frame: 1, unit: 0, total: 2, fec: 0, body: Data([0, 0, 0, 1, 0x65, 0xAA])))
    #expect(first.count == 1)
    if case .profileChanged(let value) = first[0] { #expect(value == header) }
    else { Issue.record("Expected profile change") }

    let second = assembler.put(makePacket(frame: 1, unit: 1, total: 2, fec: 0, body: Data([0, 0, 0, 1, 0x41, 0xBB])))
    #expect(second.count == 1)
    if case .frame(let frame) = second[0] {
        #expect(frame.frameIndex == 1)
        #expect(frame.isKeyframe)
        #expect(frame.data == Data([0, 0, 0, 1, 0x65, 0xAA, 0, 0, 0, 1, 0x41, 0xBB]))
    } else {
        Issue.record("Expected rebuilt frame")
    }
}

@Test func videoAssemblerDropsIncompleteFrame() {
    let header = Data([0, 0, 0, 1, 0x67, 0x64, 0x00, 0x1F])
    let assembler = PSVideoFrameAssembler(streamInfo: makeStreamInfo(header: header))
    _ = assembler.put(makePacket(frame: 1, unit: 0, total: 2, fec: 0, body: Data([0, 0, 0, 1, 0x65])))
    let next = assembler.put(makePacket(frame: 2, unit: 0, total: 1, fec: 0, body: Data([0, 0, 0, 1, 0x41, 0xCC])))
    // Frame 1 was incomplete and dropped; frame 2 is a single-unit P-frame.
    if case .frame(let frame)? = next.first(where: { if case .frame = $0 { return true } else { return false } }) {
        #expect(frame.frameIndex == 2)
        #expect(!frame.isKeyframe)
    } else {
        Issue.record("Expected frame 2")
    }
}
