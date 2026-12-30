import CoreMedia
import CoreVideo
import Foundation
import Testing
import VideoToolbox
@testable import PSKit

private func makePacket(frame: UInt16, unit: UInt16, total: UInt16, fec: UInt16, body: Data) -> PSTakionAVPacket {
    // Source units carry a 2-byte buffer-size prefix used by FEC.
    var data = Data([0x00, 0x00])
    data.append(body)
    return PSTakionAVPacket(
        isVideo: true,
        isHaptics: false,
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

@Test func hevcParameterSetsKeyframesAndLaunchSpecCodecMapping() {
    let header = Data([
        0, 0, 0, 1, 0x40, 0x01, 0x0C, 0x01, // VPS (32)
        0, 0, 0, 1, 0x42, 0x01, 0x01, 0x60, // SPS (33)
        0, 0, 0, 1, 0x44, 0x01, 0xC1,       // PPS (34)
    ])
    let sets = PSAnnexB.hevcParameterSets(from: header)
    #expect(sets.vps.count == 1)
    #expect(sets.sps.count == 1)
    #expect(sets.pps.count == 1)
    #expect(sets.vps[0] == Data([0x40, 0x01, 0x0C, 0x01]))
    #expect(sets.sps[0] == Data([0x42, 0x01, 0x01, 0x60]))
    #expect(sets.pps[0] == Data([0x44, 0x01, 0xC1]))

    let idr = Data([0, 0, 0, 1, 0x26, 0x01, 0xAA]) // IDR_W_RADL, type 19
    let cra = Data([0, 0, 0, 1, 0x2A, 0x01, 0xBB]) // CRA_NUT, type 21
    let trail = Data([0, 0, 0, 1, 0x02, 0x01, 0xCC]) // TRAIL_R, type 1
    #expect(PSAnnexB.isKeyframe(idr, codec: .h265))
    #expect(PSAnnexB.isKeyframe(cra, codec: .h265))
    #expect(!PSAnnexB.isKeyframe(trail, codec: .h265))
    #expect(!PSAnnexB.isKeyframe(idr, codec: .h264))
    #expect(PSAnnexB.isIDR(Data([0, 0, 0, 1, 0x65, 0x88])))

    #expect(PSVideoCodec.h264.launchSpecVideoCodec == "avc")
    #expect(PSVideoCodec.h264.launchSpecDynamicRange == "SDR")
    #expect(PSVideoCodec.h265.launchSpecVideoCodec == "hevc")
    #expect(PSVideoCodec.h265.launchSpecDynamicRange == "SDR")
    #expect(PSVideoCodec.h265HDR.launchSpecVideoCodec == "hevc")
    #expect(PSVideoCodec.h265HDR.launchSpecDynamicRange == "HDR")
    #expect(PSVideoCodec.h265HDR.isH265 && PSVideoCodec.h265HDR.isHDR)
    #expect(!PSVideoCodec.h265.isHDR)

    let hdrJSON = PSLaunchSpec.format(
        sessionID: "1",
        width: 1920,
        height: 1080,
        bandwidthKbps: 30_000,
        videoCodec: PSVideoCodec.h265HDR.launchSpecVideoCodec,
        dynamicRange: PSVideoCodec.h265HDR.launchSpecDynamicRange,
        handshakeKey: Data([1, 2, 3])
    )
    #expect(hdrJSON.contains("\"videoCodec\":\"hevc\""))
    #expect(hdrJSON.contains("\"dynamicRange\":\"HDR\""))
    #expect(hdrJSON.contains("\"adaptiveStreamMode\": \"resize\""))
    #expect(hdrJSON.contains("\"bwKbpsSent\":30000"))

    let h264JSON = PSLaunchSpec.format(
        sessionID: "1",
        width: 1920,
        height: 1080,
        handshakeKey: Data([1, 2, 3])
    )
    #expect(h264JSON.contains("\"videoCodec\":\"avc\""))
    #expect(h264JSON.contains("\"dynamicRange\":\"SDR\""))
    #expect(h264JSON.contains("\"bwKbpsSent\":15000"))
}


private final class EncodedHEVCBox: @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var status: OSStatus = -1
    private var sample: CMSampleBuffer?

    func store(status: OSStatus, sample: CMSampleBuffer?) {
        lock.withLock {
            self.status = status
            self.sample = sample
        }
        semaphore.signal()
    }

    func take() -> (OSStatus, CMSampleBuffer?) {
        lock.withLock { (status, sample) }
    }
}

private final class RecordingVideoFrameSink: PSVideoFrameSink, @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var storage: [PSVideoFrame] = []

    func receive(_ frame: PSVideoFrame) {
        lock.withLock { storage.append(frame) }
        semaphore.signal()
    }

    func frames() -> [PSVideoFrame] {
        lock.withLock { storage }
    }
}

private final class LockedStringBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ newValue: String) {
        lock.withLock { value = newValue }
    }

    func get() -> String? {
        lock.withLock { value }
    }
}

@Test func receiverReportsDecoderInitializationFailure() {
    let header = Data([0, 0, 0, 1, 0x67, 0x00]) // SPS only: missing PPS, so decoder init must fail.
    let sink = RecordingVideoFrameSink()
    let receiver = PSVideoReceiver(streamInfo: makeStreamInfo(header: header), codec: .h264, sink: sink)
    let semaphore = DispatchSemaphore(value: 0)
    let messageBox = LockedStringBox()
    receiver.onDecoderError = { message in
        messageBox.set(message)
        semaphore.signal()
    }

    receiver.handle(makePacket(
        frame: 1,
        unit: 0,
        total: 1,
        fec: 0,
        body: Data([0, 0, 0, 1, 0x65, 0xAA])
    ))

    #expect(semaphore.wait(timeout: .now() + 2) == .success)
    #expect(messageBox.get()?.contains("解码器") == true)
}

private struct GeneratedHEVC {
    let header: Data
    let annexB: Data
}

/// Encodes one 64x64 keyframe with VideoToolbox and converts the result to Annex B.
private func generateHEVCKeyframe() throws -> GeneratedHEVC? {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
        kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    CVPixelBufferCreate(
        kCFAllocatorDefault,
        64,
        64,
        kCVPixelFormatType_32BGRA,
        attrs as CFDictionary,
        &pixelBuffer
    )
    guard let pixelBuffer else { return nil }
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    memset(CVPixelBufferGetBaseAddress(pixelBuffer), 0x40, CVPixelBufferGetDataSize(pixelBuffer))
    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

    var session: VTCompressionSession?
    let createStatus = VTCompressionSessionCreate(
        allocator: kCFAllocatorDefault,
        width: 64,
        height: 64,
        codecType: kCMVideoCodecType_HEVC,
        encoderSpecification: nil,
        imageBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        ] as CFDictionary,
        compressedDataAllocator: nil,
        outputCallback: nil,
        refcon: nil,
        compressionSessionOut: &session
    )
    guard createStatus == noErr, let session else { return nil }
    defer { VTCompressionSessionInvalidate(session) }
    VTCompressionSessionPrepareToEncodeFrames(session)

    let box = EncodedHEVCBox()
    let encodeStatus = VTCompressionSessionEncodeFrame(
        session,
        imageBuffer: pixelBuffer,
        presentationTimeStamp: .zero,
        duration: CMTime(value: 1, timescale: 60),
        frameProperties: nil,
        infoFlagsOut: nil
    ) { status, _, sample in
        box.store(status: status, sample: sample)
    }
    guard encodeStatus == noErr else { return nil }
    VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .positiveInfinity)
    guard box.semaphore.wait(timeout: .now() + 5) == .success else { return nil }
    let (status, sample) = box.take()
    guard status == noErr, let sample, let format = CMSampleBufferGetFormatDescription(sample) else {
        return nil
    }

    var parameterSetCount = 0
    let queryStatus = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
        format,
        parameterSetIndex: 0,
        parameterSetPointerOut: nil,
        parameterSetSizeOut: nil,
        parameterSetCountOut: &parameterSetCount,
        nalUnitHeaderLengthOut: nil
    )
    guard queryStatus == noErr, parameterSetCount > 0 else { return nil }

    var header = Data()
    for index in 0..<parameterSetCount {
        var pointer: UnsafePointer<UInt8>?
        var size = 0
        let setStatus = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
            format,
            parameterSetIndex: index,
            parameterSetPointerOut: &pointer,
            parameterSetSizeOut: &size,
            parameterSetCountOut: nil,
            nalUnitHeaderLengthOut: nil
        )
        guard setStatus == noErr, let pointer, size > 0 else { return nil }
        header.append(contentsOf: [0, 0, 0, 1])
        header.append(Data(bytes: pointer, count: size))
    }

    guard let dataBuffer = CMSampleBufferGetDataBuffer(sample) else { return nil }
    var totalLength = 0
    var dataPointer: UnsafeMutablePointer<Int8>?
    let pointerStatus = CMBlockBufferGetDataPointer(
        dataBuffer,
        atOffset: 0,
        lengthAtOffsetOut: nil,
        totalLengthOut: &totalLength,
        dataPointerOut: &dataPointer
    )
    guard pointerStatus == kCMBlockBufferNoErr, let dataPointer else { return nil }
    let avcc = Data(bytes: dataPointer, count: totalLength)

    var annexB = Data()
    var offset = 0
    while offset + 4 <= avcc.count {
        let length = (Int(avcc[offset]) << 24)
            | (Int(avcc[offset + 1]) << 16)
            | (Int(avcc[offset + 2]) << 8)
            | Int(avcc[offset + 3])
        offset += 4
        guard length > 0, offset + length <= avcc.count else { return nil }
        annexB.append(contentsOf: [0, 0, 0, 1])
        annexB.append(avcc[offset..<(offset + length)])
        offset += length
    }
    guard !annexB.isEmpty else { return nil }
    return GeneratedHEVC(header: header, annexB: annexB)
}

@Test func hevcDecoderDecodesGeneratedSDRKeyframe() throws {
    guard let generated = try generateHEVCKeyframe() else {
        Issue.record("VideoToolbox HEVC encoder unavailable")
        return
    }
    #expect(PSAnnexB.isKeyframe(generated.annexB, codec: .h265))
    let sink = RecordingVideoFrameSink()
    let decoder = PSVideoDecoder(videoHeader: generated.header, codec: .h265, sink: sink)
    let unwrapped = try #require(decoder)
    unwrapped.decode(PSVideoFrameAssembler.Frame(
        frameIndex: 0,
        data: generated.annexB,
        isKeyframe: true
    ))
    #expect(sink.semaphore.wait(timeout: .now() + 5) == .success)
    let frame = try #require(sink.frames().first)
    #expect(frame.width == 64 && frame.height == 64)
    #expect(!frame.isHDR)
    let format = CVPixelBufferGetPixelFormatType(frame.pixelBuffer)
    #expect(
        format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || format == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    )
}

@Test func hevcHDRDecoderRequestsTenBitPQOutput() throws {
    guard let generated = try generateHEVCKeyframe() else {
        Issue.record("VideoToolbox HEVC encoder unavailable")
        return
    }
    let sink = RecordingVideoFrameSink()
    let decoder = PSVideoDecoder(videoHeader: generated.header, codec: .h265HDR, sink: sink)
    let unwrapped = try #require(decoder)
    unwrapped.decode(PSVideoFrameAssembler.Frame(
        frameIndex: 0,
        data: generated.annexB,
        isKeyframe: true
    ))
    #expect(sink.semaphore.wait(timeout: .now() + 5) == .success)
    let frame = try #require(sink.frames().first)
    #expect(frame.isHDR)
    #expect(CVPixelBufferGetPixelFormatType(frame.pixelBuffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
    let transfer = CVBufferCopyAttachment(
        frame.pixelBuffer,
        kCVImageBufferTransferFunctionKey,
        nil
    ) as? String
    #expect(transfer == String(kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ))
    let primaries = CVBufferCopyAttachment(
        frame.pixelBuffer,
        kCVImageBufferColorPrimariesKey,
        nil
    ) as? String
    #expect(primaries == String(kCVImageBufferColorPrimaries_ITU_R_2020))
}
