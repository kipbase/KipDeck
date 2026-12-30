import AudioToolbox
import CoreAudio
import Foundation

protocol PSAudioDecoding: AnyObject {
    /// Decodes one Opus packet into interleaved signed 16-bit little-endian PCM.
    func decode(_ packet: Data) -> Data?
}

/// Opus decoder backed by the system AudioToolbox `AudioConverter` (no bundled
/// libopus/FFmpeg dependency). PS5 game audio packets are raw Opus frames; the
/// converter needs an `OpusHead` magic cookie built from the stream audio header.
final class PSOpusDecoder: PSAudioDecoding, @unchecked Sendable {
    private let header: PSAudioHeader
    private var converter: AudioConverterRef?
    private var pendingPackets: [NSData] = []
    private var readIndex = 0

    init?(header: PSAudioHeader) {
        guard header.channels > 0,
              header.bits == 16,
              header.rate > 0,
              header.frameSize > 0
        else { return nil }
        self.header = header
        let channels = UInt32(header.channels)
        let sampleRate = Double(header.rate)

        var inputFormat = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatOpus,
            mFormatFlags: 0,
            mBytesPerPacket: 0,
            mFramesPerPacket: header.frameSize,
            mBytesPerFrame: 0,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 0,
            mReserved: 0
        )
        var outputFormat = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: channels * 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: channels * 2,
            mChannelsPerFrame: channels,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var created: AudioConverterRef?
        guard AudioConverterNew(&inputFormat, &outputFormat, &created) == noErr, let created else {
            return nil
        }
        guard let cookie = Self.makeOpusHead(header: header) else {
            AudioConverterDispose(created)
            return nil
        }
        let cookieStatus = cookie.withUnsafeBytes { raw in
            AudioConverterSetProperty(
                created,
                kAudioConverterDecompressionMagicCookie,
                UInt32(cookie.count),
                raw.baseAddress!
            )
        }
        guard cookieStatus == noErr else {
            AudioConverterDispose(created)
            return nil
        }
        self.converter = created
    }

    deinit {
        if let converter {
            AudioConverterDispose(converter)
        }
    }

    private static func makeOpusHead(header: PSAudioHeader) -> Data? {
        guard let magic = "OpusHead".data(using: .ascii) else { return nil }
        var cookie = Data()
        cookie.append(magic)
        cookie.append(1)                 // version
        cookie.append(header.channels)   // channel count
        cookie.append(contentsOf: [0, 0]) // pre-skip (little-endian)
        var rate = header.rate.littleEndian
        withUnsafeBytes(of: &rate) { cookie.append(contentsOf: $0) }
        cookie.append(contentsOf: [0, 0]) // output gain
        cookie.append(0)                 // channel mapping family
        return cookie
    }

    func decode(_ packet: Data) -> Data? {
        guard let converter, !packet.isEmpty else { return nil }
        pendingPackets.append(packet as NSData)

        let channels = Int(header.channels)
        let frameCapacity = Int(header.frameSize)
        let byteCapacity = frameCapacity * channels * 2
        var pcm = [UInt8](repeating: 0, count: byteCapacity)
        var outputFrames = UInt32(frameCapacity)
        let context = Unmanaged.passUnretained(self).toOpaque()

        let status = pcm.withUnsafeMutableBytes { raw -> OSStatus in
            var outputList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(byteCapacity),
                    mData: raw.baseAddress
                )
            )
            return AudioConverterFillComplexBuffer(
                converter,
                { _, ioPacketCount, ioData, ioPacketDescription, userData in
                    guard let userData else { return 1 }
                    let decoder = Unmanaged<PSOpusDecoder>.fromOpaque(userData).takeUnretainedValue()
                    guard decoder.readIndex < decoder.pendingPackets.count else {
                        ioPacketCount.pointee = 0
                        return 1 // no more input for now
                    }
                    let data = decoder.pendingPackets[decoder.readIndex]
                    decoder.readIndex += 1
                    ioPacketCount.pointee = 1
                    ioData.pointee.mNumberBuffers = 1
                    ioData.pointee.mBuffers.mNumberChannels = UInt32(decoder.header.channels)
                    ioData.pointee.mBuffers.mDataByteSize = UInt32(data.length)
                    ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: data.bytes)
                    if let description = ioPacketDescription?.pointee {
                        description[0].mStartOffset = 0
                        description[0].mVariableFramesInPacket = 0
                        description[0].mDataByteSize = UInt32(data.length)
                    }
                    return noErr
                },
                context,
                &outputFrames,
                &outputList,
                nil
            )
        }

        if readIndex > 0 {
            pendingPackets.removeFirst(readIndex)
            readIndex = 0
        }

        let producedBytes = Int(outputFrames) * channels * 2
        guard (status == noErr || (status == 1 && outputFrames > 0)),
              producedBytes > 0,
              producedBytes <= pcm.count
        else { return nil }
        return Data(pcm.prefix(producedBytes))
    }
}