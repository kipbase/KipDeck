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

    /// HEVC NAL header is two bytes: forbidden_zero_bit(1) + nal_unit_type(6) + layer_id(6) + tid(3).
    static func hevcNalUnitType(_ nal: Data) -> UInt8? {
        guard nal.count >= 2 else { return nil }
        return (nal[nal.startIndex] >> 1) & 0x3f
    }

    static func hevcParameterSets(
        from header: Data
    ) -> (vps: [Data], sps: [Data], pps: [Data], sei: [Data]) {
        var vps: [Data] = []
        var sps: [Data] = []
        var pps: [Data] = []
        var sei: [Data] = []
        for nal in nalUnits(in: header) {
            switch hevcNalUnitType(nal) {
            case 32: vps.append(nal)
            case 33: sps.append(nal)
            case 34: pps.append(nal)
            case 39, 40: sei.append(nal)
            default: break
            }
        }
        return (vps, sps, pps, sei)
    }

    static func isIDR(_ frame: Data) -> Bool {
        for nal in nalUnits(in: frame) {
            if let first = nal.first, first & 0x1f == 5 { return true }
        }
        return false
    }

    /// HEVC IRAP pictures include BLA/IDR/CRA (NAL types 16...21), all of which
    /// are valid random-access starting points for a decoder.
    static func isHEVCKeyframe(_ frame: Data) -> Bool {
        for nal in nalUnits(in: frame) {
            if let type = hevcNalUnitType(nal), (16...21).contains(type) { return true }
        }
        return false
    }

    static func isKeyframe(_ frame: Data, codec: PSVideoCodec) -> Bool {
        codec.isH265 ? isHEVCKeyframe(frame) : isIDR(frame)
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
/// Uses Chiaki's frame processor semantics: FEC recovery, frame-gap reporting
/// and packet-loss statistics.
final class PSVideoFrameAssembler {
    struct Frame: Sendable {
        let frameIndex: UInt16
        let data: Data
        let isKeyframe: Bool
    }

    enum Event {
        case profileChanged(Data)
        case frame(Frame)
        case corruptFrames(start: UInt16, end: UInt16)
        case fecFailed(frameIndex: UInt16)
    }

    private let profiles: [PSTakionStreamInfo.Resolution]
    private let codec: PSVideoCodec
    private let processor = PSFrameProcessor()
    private var profileIndex: Int = -1
    private var frameIndexCur: Int32 = -1
    private var frameIndexPrev: Int32 = -1
    private var frameIndexPrevComplete: UInt16 = 0
    var packetStats: PSPacketStats?

    init(streamInfo: PSTakionStreamInfo, codec: PSVideoCodec = .h264) {
        self.profiles = streamInfo.resolutions
        self.codec = codec
    }

    func put(_ packet: PSTakionAVPacket) -> [Event] {
        guard packet.isVideo else { return [] }
        var events: [Event] = []
        let frameIndex = packet.frameIndex

        if frameIndexCur >= 0,
           PSReorderQueue<Int>.isOlder(frameIndex, than: UInt16(truncatingIfNeeded: frameIndexCur)) {
            return events
        }

        if profileIndex < 0 || profileIndex != Int(packet.adaptiveStreamIndex) {
            guard Int(packet.adaptiveStreamIndex) < profiles.count else { return events }
            profileIndex = Int(packet.adaptiveStreamIndex)
            events.append(.profileChanged(profiles[profileIndex].videoHeader))
        }

        let isNewFrame = frameIndexCur < 0
            || PSReorderQueue<Int>.isNewer(frameIndex, than: UInt16(truncatingIfNeeded: frameIndexCur))
        if isNewFrame {
            if let packetStats {
                processor.reportPacketStats(into: packetStats)
            }
            if frameIndexCur >= 0 && frameIndexPrev != frameIndexCur {
                flushFrame(into: &events)
            }
            let nextExpected = frameIndexPrevComplete &+ 1
            if PSReorderQueue<Int>.isNewer(frameIndex, than: nextExpected)
                && !(frameIndex == 1 && frameIndexCur < 0) {
                events.append(.corruptFrames(start: nextExpected, end: frameIndex &- 1))
            }
            frameIndexCur = Int32(frameIndex)
            guard processor.allocateFrame(for: packet) else { return events }
        }

        guard processor.putUnit(packet) else { return events }

        if frameIndexCur != frameIndexPrev {
            if processor.flushPossible || packet.unitIndex == packet.unitsInFrameTotal &- 1 {
                flushFrame(into: &events)
            }
        }
        return events
    }

    private func flushFrame(into events: inout [Event]) {
        let (result, data) = processor.flush()
        switch result {
        case .failed:
            return
        case .fecFailed:
            let nextExpected = frameIndexPrevComplete &+ 1
            let current = UInt16(truncatingIfNeeded: frameIndexCur)
            events.append(.corruptFrames(start: nextExpected, end: current))
            events.append(.fecFailed(frameIndex: current))
            frameIndexPrev = frameIndexCur
        case .success, .fecSuccess:
            let current = UInt16(truncatingIfNeeded: frameIndexCur)
            events.append(.frame(Frame(
                frameIndex: current,
                data: data,
                isKeyframe: PSAnnexB.isKeyframe(data, codec: codec)
            )))
            frameIndexPrev = frameIndexCur
            frameIndexPrevComplete = current
        }
    }
}

/// Decodes PS5 H.264 / HEVC access units with VideoToolbox and forwards frames to a sink.
final class PSDecodeStats: @unchecked Sendable {
    private let lock = NSLock()
    private var totalMilliseconds = 0.0
    private var sampleCount = 0

    func record(milliseconds: Double) {
        lock.withLock {
            totalMilliseconds += milliseconds
            sampleCount += 1
        }
    }

    func takeAverageMilliseconds() -> Double? {
        lock.withLock {
            guard sampleCount > 0 else { return nil }
            let average = totalMilliseconds / Double(sampleCount)
            totalMilliseconds = 0
            sampleCount = 0
            return average
        }
    }
}

final class PSVideoDecoder: @unchecked Sendable {
    private let codec: PSVideoCodec
    private let formatDescription: CMVideoFormatDescription
    private let session: VTDecompressionSession
    private let sink: PSVideoFrameSink
    private let decodeStats: PSDecodeStats?
    private let onDecodeFailure: (@Sendable () -> Void)?
    private let stateLock = NSLock()
    private var waitingForKeyframe = true
    private var lastFrameIndex: UInt16?

    init?(
        videoHeader: Data,
        codec: PSVideoCodec,
        sink: PSVideoFrameSink,
        decodeStats: PSDecodeStats? = nil,
        onDecodeFailure: (@Sendable () -> Void)? = nil
    ) {
        guard let format = Self.makeFormatDescription(videoHeader: videoHeader, codec: codec) else {
            return nil
        }
        self.codec = codec
        self.formatDescription = format

        let pixelFormats: [OSType]
        if codec.isHDR {
            pixelFormats = [kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange]
        } else if codec.isH265 {
            // HEVC SDR is normally 8-bit, but a Main10 stream can be decoded
            // into 10-bit P010 if VideoToolbox refuses the 8-bit output.
            pixelFormats = [
                kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            ]
        } else {
            pixelFormats = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange]
        }

        let decoderSpecification: CFDictionary? = codec.isH265
            ? ([kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String: true] as CFDictionary)
            : nil

        var createdSession: VTDecompressionSession?
        for pixelFormat in pixelFormats {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            var output: VTDecompressionSession?
            let status = VTDecompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                formatDescription: format,
                decoderSpecification: decoderSpecification,
                imageBufferAttributes: attributes as CFDictionary,
                outputCallback: nil,
                decompressionSessionOut: &output
            )
            if status == noErr, let output {
                createdSession = output
                break
            }
        }
        guard let createdSession else { return nil }
        self.session = createdSession
        self.sink = sink
        self.decodeStats = decodeStats
        self.onDecodeFailure = onDecodeFailure
    }

    deinit {
        VTDecompressionSessionInvalidate(session)
    }

    private static func makeFormatDescription(
        videoHeader: Data,
        codec: PSVideoCodec
    ) -> CMVideoFormatDescription? {
        let parameterSets: [Data]
        let extensions: [String: Any]?

        switch codec {
        case .h264:
            let sets = PSAnnexB.h264ParameterSets(from: videoHeader)
            guard !sets.sps.isEmpty, !sets.pps.isEmpty else { return nil }
            parameterSets = sets.sps + sets.pps
            extensions = nil

        case .h265, .h265HDR:
            let sets = PSAnnexB.hevcParameterSets(from: videoHeader)
            guard !sets.vps.isEmpty, !sets.sps.isEmpty, !sets.pps.isEmpty else { return nil }
            parameterSets = sets.vps + sets.sps + sets.pps + sets.sei
            if codec.isHDR {
                extensions = [
                    kCMFormatDescriptionExtension_ColorPrimaries as String:
                        kCMFormatDescriptionColorPrimaries_ITU_R_2020,
                    kCMFormatDescriptionExtension_TransferFunction as String:
                        kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                    kCMFormatDescriptionExtension_YCbCrMatrix as String:
                        kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
                    kCMFormatDescriptionExtension_FullRangeVideo as String: false,
                ]
            } else {
                extensions = [
                    kCMFormatDescriptionExtension_ColorPrimaries as String:
                        kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
                    kCMFormatDescriptionExtension_TransferFunction as String:
                        kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                    kCMFormatDescriptionExtension_YCbCrMatrix as String:
                        kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
                    kCMFormatDescriptionExtension_FullRangeVideo as String: false,
                ]
            }
        }

        let buffers: [UnsafeMutablePointer<UInt8>] = parameterSets.map { data in
            let pointer = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
            data.copyBytes(to: pointer, count: data.count)
            return pointer
        }
        defer { buffers.forEach { $0.deallocate() } }
        let pointers: [UnsafePointer<UInt8>] = buffers.map { UnsafePointer($0) }
        let sizes = parameterSets.map(\.count)

        var format: CMVideoFormatDescription?
        let status: OSStatus
        if codec.isH265 {
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: parameterSets.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                extensions: extensions.map { $0 as CFDictionary },
                formatDescriptionOut: &format
            )
        } else {
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: parameterSets.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                formatDescriptionOut: &format
            )
        }
        guard status == noErr, let format else { return nil }
        return format
    }

    private func tagColorAttachments(on pixelBuffer: CVPixelBuffer) {
        if codec.isHDR {
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferColorPrimariesKey,
                kCVImageBufferColorPrimaries_ITU_R_2020,
                .shouldPropagate
            )
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferTransferFunctionKey,
                kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ,
                .shouldPropagate
            )
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferYCbCrMatrixKey,
                kCVImageBufferYCbCrMatrix_ITU_R_2020,
                .shouldPropagate
            )
        } else if codec.isH265,
                  CVBufferCopyAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey, nil) == nil {
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferColorPrimariesKey,
                kCVImageBufferColorPrimaries_ITU_R_709_2,
                .shouldPropagate
            )
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferTransferFunctionKey,
                kCVImageBufferTransferFunction_ITU_R_709_2,
                .shouldPropagate
            )
            CVBufferSetAttachment(
                pixelBuffer,
                kCVImageBufferYCbCrMatrixKey,
                kCVImageBufferYCbCrMatrix_ITU_R_709_2,
                .shouldPropagate
            )
        }
    }

    func decode(_ frame: PSVideoFrameAssembler.Frame) {
        let needsKeyframe = stateLock.withLock { waitingForKeyframe }
        if needsKeyframe {
            guard frame.isKeyframe else { return }
            stateLock.withLock { waitingForKeyframe = false }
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
        let submitTime = ProcessInfo.processInfo.systemUptime
        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [],
            infoFlagsOut: &infoFlags
        ) { [weak self] status, _, imageBuffer, presentationTime, duration in
            guard let self else { return }
            if status != noErr {
                self.stateLock.withLock { self.waitingForKeyframe = true }
                self.onDecodeFailure?()
                return
            }
            guard let imageBuffer else { return }
            self.tagColorAttachments(on: imageBuffer)
            let latencyMs = (ProcessInfo.processInfo.systemUptime - submitTime) * 1_000
            self.decodeStats?.record(milliseconds: max(0, latencyMs))
            let videoFrame = PSVideoFrame(
                pixelBuffer: imageBuffer,
                presentationTime: presentationTime,
                duration: duration,
                isHDR: self.codec.isHDR
            )
            self.sink.receive(videoFrame)
        }
        if decodeStatus != noErr {
            stateLock.withLock { waitingForKeyframe = true }
            onDecodeFailure?()
        }
    }
}

/// Drives video packet reassembly and decoding for a PS5 stream session.
final class PSVideoReceiver: @unchecked Sendable {
    private let assembler: PSVideoFrameAssembler
    private let codec: PSVideoCodec
    private let sink: PSVideoFrameSink
    private let stateLock = NSLock()
    private var decoder: PSVideoDecoder?
    private var currentHeader: Data?
    private var waitingForIDR = false
    private var lastIDRRequestMs: Double = 0
    private var decoderRecreatePending = false
    private var decoderFailureCount = 0
    private var lastDecoderFailureMs: Double = 0
    private var didReportDecoderError = false
    private(set) var framesDecoded = 0
    var onFirstFrame: (@Sendable () -> Void)?
    var onCorruptFrame: (@Sendable (UInt16, UInt16) -> Void)?
    var onIDRRequest: (@Sendable () -> Void)?
    var onDecoderError: (@Sendable (String) -> Void)?

    var packetStats: PSPacketStats? {
        get { assembler.packetStats }
        set { assembler.packetStats = newValue }
    }

    var decodeStats: PSDecodeStats?

    init(streamInfo: PSTakionStreamInfo, codec: PSVideoCodec = .h264, sink: PSVideoFrameSink) {
        self.assembler = PSVideoFrameAssembler(streamInfo: streamInfo, codec: codec)
        self.codec = codec
        self.sink = sink
    }

    func handle(_ packet: PSTakionAVPacket) {
        guard packet.isVideo else { return }
        for event in assembler.put(packet) {
            switch event {
            case .profileChanged(let header):
                guard header != currentHeader else { continue }
                currentHeader = header
                decoder = makeDecoder(header: header)
            case .corruptFrames(let start, let end):
                onCorruptFrame?(start, end)
            case .fecFailed:
                requestIDR(force: true)
            case .frame(let frame):
                recreateDecoderIfNeeded()
                if isWaitingForIDR() {
                    if frame.isKeyframe {
                        markWaitingForIDR(false, resetFailures: true)
                    } else {
                        requestIDR(force: false)
                        continue
                    }
                }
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

    private func makeDecoder(header: Data) -> PSVideoDecoder? {
        let decoder = PSVideoDecoder(
            videoHeader: header,
            codec: codec,
            sink: sink,
            decodeStats: decodeStats
        ) { [weak self] in
            self?.handleDecoderFailure()
        }
        if decoder == nil {
            stateLock.withLock { decoderRecreatePending = false }
            onDecoderError?("PlayStation 视频解码器初始化失败。")
        }
        return decoder
    }

    private func recreateDecoderIfNeeded() {
        let shouldRecreate = stateLock.withLock { () -> Bool in
            guard decoderRecreatePending else { return false }
            decoderRecreatePending = false
            return true
        }
        guard shouldRecreate, let header = currentHeader else { return }
        decoder = makeDecoder(header: header)
        stateLock.withLock { waitingForIDR = true }
    }

    private func handleDecoderFailure() {
        let now = Self.nowMilliseconds()
        var shouldRequestIDR = false
        var shouldReportError = false
        stateLock.withLock {
            if now - lastDecoderFailureMs > 5_000 {
                decoderFailureCount = 0
            }
            lastDecoderFailureMs = now
            decoderFailureCount += 1
            if decoderFailureCount == 1 || decoderFailureCount == 3 {
                decoderRecreatePending = true
            }
            if decoderFailureCount >= 4, !didReportDecoderError {
                didReportDecoderError = true
                shouldReportError = true
            }
            if now - lastIDRRequestMs >= 1_000 {
                waitingForIDR = true
                lastIDRRequestMs = now
                shouldRequestIDR = true
            } else {
                waitingForIDR = true
            }
        }
        if shouldRequestIDR {
            onIDRRequest?()
        }
        if shouldReportError {
            onDecoderError?("PlayStation 视频解码连续失败。")
        }
    }

    private func requestIDR(force: Bool) {
        let now = Self.nowMilliseconds()
        let shouldSend = stateLock.withLock { () -> Bool in
            if !force && now - lastIDRRequestMs < 1_000 {
                waitingForIDR = true
                return false
            }
            waitingForIDR = true
            lastIDRRequestMs = now
            return true
        }
        if shouldSend {
            onIDRRequest?()
        }
    }

    private func isWaitingForIDR() -> Bool {
        stateLock.withLock { waitingForIDR }
    }

    private func markWaitingForIDR(_ waiting: Bool, resetFailures: Bool) {
        stateLock.withLock {
            waitingForIDR = waiting
            if resetFailures {
                decoderFailureCount = 0
                didReportDecoderError = false
            }
        }
    }

    private static func nowMilliseconds() -> Double {
        ProcessInfo.processInfo.systemUptime * 1_000
    }
}
