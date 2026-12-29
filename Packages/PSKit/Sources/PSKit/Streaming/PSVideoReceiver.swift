import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

enum PSAnnexB {
    /// Splits an Annex B byte stream into NAL units without start codes.
    static func nalUnits(in data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var ranges: [(start: Int, end: Int)] = []
        var i = 0
        var nalStart: Int?
        while i + 2 < bytes.count {
            let isFour = i + 3 < bytes.count && bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1
            let isThree = bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 1
            if isFour || isThree {
                if let start = nalStart, i > start {
                    ranges.append((start, i))
                }
                i += isFour ? 4 : 3
                nalStart = i
            } else {
                i += 1
            }
        }
        if let start = nalStart, start < bytes.count {
            var end = bytes.count
            while end > start, bytes[end - 1] == 0 { end -= 1 }
            ranges.append((start, end))
        }
        return ranges.map { Data(bytes[$0.start..<$0.end]) }
    }

    static func h264ParameterSets(from header: Data) -> (sps: [Data], pps: [Data]) {
        var sps: [Data] = []
        var pps: [Data] = []
        for nal in nalUnits(in: header) {
            guard let first = nal.first else { continue }
            switch first & 0x1f {
            case 7: sps.append(nal)
            case 8: pps.append(nal)
            default: break
            }
        }
        return (sps, pps)
    }

    static func isIDR(_ frame: Data) -> Bool {
        for nal in nalUnits(in: frame) {
            if let first = nal.first, first & 0x1f == 5 { return true }
        }
        return false
    }

    /// Converts Annex B to AVCC (4-byte length prefixes) expected by VideoToolbox.
    static func accessUnit(from frame: Data) -> Data {
        var out = Data()
        for nal in nalUnits(in: frame) {
            var length = UInt32(nal.count).bigEndian
            withUnsafeBytes(of: &length) { out.append(contentsOf: $0) }
            out.append(nal)
        }
        return out
    }
}

/// Reassembles Takion video packets into complete Annex B access units.
final class PSVideoFrameAssembler {
    struct Frame: Sendable {
        let frameIndex: UInt16
        let data: Data
        let isKeyframe: Bool
    }

    enum Event {
        case profileChanged(Data)
        case frame(Frame)
    }

    private let profiles: [PSTakionStreamInfo.Resolution]
    private var profileIndex: Int = -1
    private var frameActive = false
    private var currentFrameIndex: UInt16 = 0
    private var unitsSourceExpected = 0
    private var unitsTotal = 0
    private var slots: [Data?] = []

    init(streamInfo: PSTakionStreamInfo) {
        self.profiles = streamInfo.resolutions
    }

    func put(_ packet: PSTakionAVPacket) -> [Event] {
        guard packet.isVideo else { return [] }
        var events: [Event] = []
        if profileIndex != Int(packet.adaptiveStreamIndex) {
            guard Int(packet.adaptiveStreamIndex) < profiles.count else { return [] }
            profileIndex = Int(packet.adaptiveStreamIndex)
            events.append(.profileChanged(profiles[profileIndex].videoHeader))
        }

        if !frameActive {
            beginFrame(packet)
        } else if isNewer(packet.frameIndex, than: currentFrameIndex) {
            _ = finishFrame() // discard incomplete previous frame
            beginFrame(packet)
        } else if isOlder(packet.frameIndex, than: currentFrameIndex) {
            return events
        }

        guard packet.unitIndex < unitsTotal, packet.unitIndex < slots.count else { return events }
        if slots[Int(packet.unitIndex)] == nil {
            slots[Int(packet.unitIndex)] = packet.data
        }

        let sourceReceived = slots.prefix(unitsSourceExpected).compactMap { $0 }.count
        if packet.unitIndex == UInt16(unitsTotal - 1) || sourceReceived == unitsSourceExpected {
            if let frame = finishFrame() {
                events.append(.frame(frame))
            }
        }
        return events
    }

    private func beginFrame(_ packet: PSTakionAVPacket) {
        frameActive = true
        currentFrameIndex = packet.frameIndex
        unitsTotal = Int(packet.unitsInFrameTotal)
        unitsSourceExpected = max(1, unitsTotal - Int(packet.unitsInFrameFEC))
        slots = Array(repeating: nil, count: unitsTotal)
    }

    private func finishFrame() -> Frame? {
        guard frameActive, unitsSourceExpected <= slots.count else {
            frameActive = false
            return nil
        }
        var out = Data()
        for i in 0..<unitsSourceExpected {
            guard let unit = slots[i], unit.count >= 2 else {
                frameActive = false
                return nil
            }
            // Each source unit starts with a 2-byte buffer-size prefix used by FEC.
            out.append(unit.subdata(in: 2..<unit.count))
        }
        frameActive = false
        return Frame(frameIndex: currentFrameIndex, data: out, isKeyframe: PSAnnexB.isIDR(out))
    }

    private func isNewer(_ lhs: UInt16, than rhs: UInt16) -> Bool {
        Int16(bitPattern: lhs &- rhs) > 0
    }

    private func isOlder(_ lhs: UInt16, than rhs: UInt16) -> Bool {
        Int16(bitPattern: lhs &- rhs) < 0
    }
}

/// Decodes PS5 H.264 access units with VideoToolbox and forwards frames to a sink.
final class PSH264Decoder {
    private let formatDescription: CMVideoFormatDescription
    private let session: VTDecompressionSession
    private let sink: PSVideoFrameSink
    private var waitingForKeyframe = true
    private var lastFrameIndex: UInt16?

    init?(videoHeader: Data, sink: PSVideoFrameSink) {
        let sets = PSAnnexB.h264ParameterSets(from: videoHeader)
        let parameterSets = sets.sps + sets.pps
        guard !sets.sps.isEmpty, !sets.pps.isEmpty else { return nil }

        var format: CMVideoFormatDescription?
        let buffers: [UnsafeMutablePointer<UInt8>] = parameterSets.map { data in
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
            data.copyBytes(to: pointer, count: data.count)
            return pointer
        }
        defer { buffers.forEach { $0.deallocate() } }
        let pointers: [UnsafePointer<UInt8>] = buffers.map { UnsafePointer($0) }
        let sizes = parameterSets.map(\.count)
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: kCFAllocatorDefault,
            parameterSetCount: parameterSets.count,
            parameterSetPointers: pointers,
            parameterSetSizes: sizes,
            nalUnitHeaderLength: 4,
            formatDescriptionOut: &format
        )
        guard status == noErr, let format else { return nil }
        self.formatDescription = format

        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        var output: VTDecompressionSession?
        let imageAttributes = attributes as CFDictionary
        let createStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: format,
            decoderSpecification: nil,
            imageBufferAttributes: imageAttributes,
            outputCallback: nil,
            decompressionSessionOut: &output
        )
        guard createStatus == noErr, let output else { return nil }
        self.session = output
        self.sink = sink
    }

    deinit {
        VTDecompressionSessionInvalidate(session)
    }

    func decode(_ frame: PSVideoFrameAssembler.Frame) {
        if waitingForKeyframe {
            guard frame.isKeyframe else { return }
            waitingForKeyframe = false
        }
        let avcc = PSAnnexB.accessUnit(from: frame.data)
        guard !avcc.isEmpty else { return }

        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: avcc.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: avcc.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else { return }
        let replaceStatus = avcc.withUnsafeBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: avcc.count)
        }
        guard replaceStatus == kCMBlockBufferNoErr else { return }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 60),
            presentationTimeStamp: CMTime(value: Int64(frame.frameIndex), timescale: 60),
            decodeTimeStamp: .invalid
        )
        var sampleSize = avcc.count
        var sampleBuffer: CMSampleBuffer?
        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else { return }

        var infoFlags = VTDecodeInfoFlags()
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: &infoFlags
        ) { [weak self] status, _, imageBuffer, presentationTime, duration in
            guard let self else { return }
            if status != noErr {
                self.waitingForKeyframe = true
                return
            }
            guard let imageBuffer else { return }
            let videoFrame = PSVideoFrame(
                pixelBuffer: imageBuffer,
                presentationTime: presentationTime,
                duration: duration,
                isHDR: false
            )
            self.sink.receive(videoFrame)
        }
        if decodeStatus != noErr {
            waitingForKeyframe = true
        }
    }
}

/// Drives video packet reassembly and decoding for a PS5 stream session.
final class PSVideoReceiver {
    private let assembler: PSVideoFrameAssembler
    private let sink: PSVideoFrameSink
    private var decoder: PSH264Decoder?
    private var currentHeader: Data?
    private(set) var framesDecoded = 0
    var onFirstFrame: (@Sendable () -> Void)?

    init(streamInfo: PSTakionStreamInfo, sink: PSVideoFrameSink) {
        self.assembler = PSVideoFrameAssembler(streamInfo: streamInfo)
        self.sink = sink
    }

    func handle(_ packet: PSTakionAVPacket) {
        guard packet.isVideo else { return }
        for event in assembler.put(packet) {
            switch event {
            case .profileChanged(let header):
                guard header != currentHeader else { continue }
                currentHeader = header
                decoder = PSH264Decoder(videoHeader: header, sink: sink)
            case .frame(let frame):
                guard let decoder else { continue }
                let wasZero = framesDecoded == 0
                decoder.decode(frame)
                framesDecoded += 1
                if wasZero {
                    onFirstFrame?()
                }
            }
        }
    }
}
