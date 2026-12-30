import CoreMedia
import CoreVideo
import Foundation

/// Video codec requested from a PlayStation console through the LaunchSpec.
public enum PSVideoCodec: String, Codable, Hashable, Sendable {
    case h264
    case h265
    case h265HDR = "h265_hdr"

    public var isH265: Bool {
        self == .h265 || self == .h265HDR
    }

    public var isHDR: Bool {
        self == .h265HDR
    }

    /// LaunchSpec request fields. PS5 accepts HEVC and HDR independently.
    public var launchSpecVideoCodec: String {
        isH265 ? "hevc" : "avc"
    }

    public var launchSpecDynamicRange: String {
        isHDR ? "HDR" : "SDR"
    }

    /// Human-readable codec name used by the statistics HUD.
    public var displayName: String {
        switch self {
        case .h264: "H.264"
        case .h265: "H.265"
        case .h265HDR: "H.265 HDR"
        }
    }
}

/// Requested Remote Play resolution. PS5 Remote Play supports up to 1080p.
public enum PSStreamResolution: Hashable, Sendable {
    case r720p
    case r1080p

    public var width: UInt32 {
        switch self {
        case .r720p: 1_280
        case .r1080p: 1_920
        }
    }

    public var height: UInt32 {
        switch self {
        case .r720p: 720
        case .r1080p: 1_080
        }
    }
}

public enum PSStreamError: Error, Equatable, Sendable, LocalizedError {
    case notImplemented(String)
    case notRegistered
    case authenticationRequired
    case connectionFailed(String)
    case protocolViolation(String)
    case remotePlayEnded
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notImplemented(let feature):
            return "\(feature) is not implemented yet."
        case .notRegistered:
            return "This console has not been registered yet."
        case .authenticationRequired:
            return "PSN sign-in is required."
        case .connectionFailed(let message):
            return "Could not connect to the PlayStation console: \(message)"
        case .protocolViolation(let message):
            return "PlayStation protocol error: \(message)"
        case .remotePlayEnded:
            return "The console ended Remote Play."
        case .cancelled:
            return "The connection was cancelled."
        }
    }
}

/// Fine-grained setup milestones for PlayStation Remote Play (not Xbox WebRTC).
public enum PSStreamSetupStage: Int, Sendable, Equatable, CaseIterable {
    case preparingSession
    case controlChannel
    case takionHandshake
    case streamSetup
    case waitingForFirstFrame
    case streaming
}

public enum PSStreamPhase: Equatable, Sendable {
    case idle
    case preparing
    case discovering
    case registering
    case waking
    case connecting
    case handshaking
    case negotiating
    case waitingForFirstFrame
    case streaming
    case disconnecting
    case failed(PSStreamError)

    public var isTerminal: Bool {
        switch self {
        case .idle, .failed:
            return true
        default:
            return false
        }
    }
}

public struct PSStreamStatistics: Codable, Hashable, Sendable {
    public var width: Int?
    public var height: Int?
    public var framesPerSecond: Double?
    public var bitrateMbps: Double?
    public var networkLatencyMs: Double?
    public var decodeLatencyMs: Double?
    public var packetsLost: Int?
    public var framesDropped: Int?
    public var codec: String?
    public var packetLossPercent: Double?
    public var audioBitrateMbps: Double?
    public var audioCodec: String?
    public var audioSampleRate: Int?
    public var audioChannels: Int?
    public var audioConcealedFrames: Int?
    public var audioLatencyMs: Double?

    public init(
        width: Int? = nil,
        height: Int? = nil,
        framesPerSecond: Double? = nil,
        bitrateMbps: Double? = nil,
        networkLatencyMs: Double? = nil,
        decodeLatencyMs: Double? = nil,
        packetsLost: Int? = nil,
        framesDropped: Int? = nil,
        codec: String? = nil,
        packetLossPercent: Double? = nil,
        audioBitrateMbps: Double? = nil,
        audioCodec: String? = nil,
        audioSampleRate: Int? = nil,
        audioChannels: Int? = nil,
        audioConcealedFrames: Int? = nil,
        audioLatencyMs: Double? = nil
    ) {
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
        self.bitrateMbps = bitrateMbps
        self.networkLatencyMs = networkLatencyMs
        self.decodeLatencyMs = decodeLatencyMs
        self.packetsLost = packetsLost
        self.framesDropped = framesDropped
        self.codec = codec
        self.packetLossPercent = packetLossPercent
        self.audioBitrateMbps = audioBitrateMbps
        self.audioCodec = audioCodec
        self.audioSampleRate = audioSampleRate
        self.audioChannels = audioChannels
        self.audioConcealedFrames = audioConcealedFrames
        self.audioLatencyMs = audioLatencyMs
    }
}

/// A decoded video frame ready for KipDeck's shared StreamRenderer.
public struct PSVideoFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let presentationTime: CMTime
    public let duration: CMTime
    public let isHDR: Bool

    public init(
        pixelBuffer: CVPixelBuffer,
        presentationTime: CMTime,
        duration: CMTime,
        isHDR: Bool = false
    ) {
        self.pixelBuffer = pixelBuffer
        self.presentationTime = presentationTime
        self.duration = duration
        self.isHDR = isHDR
    }

    public var width: Int { CVPixelBufferGetWidth(pixelBuffer) }
    public var height: Int { CVPixelBufferGetHeight(pixelBuffer) }
}

/// Audio header sent in Takion STREAMINFO (14 bytes, same layout as Chiaki's
/// `ChiakiAudioHeader`).
public struct PSAudioHeader: Equatable, Sendable {
    public let channels: UInt8
    public let bits: UInt8
    public let rate: UInt32
    public let frameSize: UInt32
    public let unknown: UInt32

    public static let fallback = PSAudioHeader(
        channels: 2,
        bits: 16,
        rate: 48_000,
        frameSize: 480,
        unknown: 1
    )

    public init(channels: UInt8, bits: UInt8, rate: UInt32, frameSize: UInt32, unknown: UInt32) {
        self.channels = channels
        self.bits = bits
        self.rate = rate
        self.frameSize = frameSize
        self.unknown = unknown
    }

    public init?(data: Data) {
        guard data.count >= 14 else { return nil }
        let bytes = [UInt8](data.prefix(14))
        let channels = bytes[0]
        let bits = bytes[1]
        let rate = Self.readUInt32BE(bytes, at: 2)
        let frameSize = Self.readUInt32BE(bytes, at: 6)
        let unknown = Self.readUInt32BE(bytes, at: 10)
        guard channels > 0, channels <= 8,
              bits == 16,
              rate >= 8_000, rate <= 192_000,
              frameSize > 0, frameSize <= 5_760
        else { return nil }
        self.init(channels: channels, bits: bits, rate: rate, frameSize: frameSize, unknown: unknown)
    }

    private static func readUInt32BE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }
}

/// Decoded PCM audio ready for a CoreAudio output device.
public struct PSAudioFrame: Sendable {
    public let pcm: Data
    public let sampleRate: Double
    public let channelCount: Int
    public let presentationTime: CMTime
    public let duration: CMTime

    public init(
        pcm: Data,
        sampleRate: Double = 48_000,
        channelCount: Int = 2,
        presentationTime: CMTime,
        duration: CMTime
    ) {
        self.pcm = pcm
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.presentationTime = presentationTime
        self.duration = duration
    }
}

public protocol PSVideoFrameSink: AnyObject, Sendable {
    func receive(_ frame: PSVideoFrame)
}

public protocol PSAudioFrameSink: AnyObject, Sendable {
    func receive(_ frame: PSAudioFrame)
}

/// A frame from the PS5 haptics stream carried inside Takion audio packets.
/// The payload is interleaved stereo little-endian Int16 PCM.
public struct PSHapticsFrame: Sendable {
    public let frameIndex: UInt16
    public let data: Data

    public init(frameIndex: UInt16, data: Data) {
        self.frameIndex = frameIndex
        self.data = data
    }
}

public protocol PSHapticsFrameSink: AnyObject, Sendable {
    func receive(_ frame: PSHapticsFrame)
}

/// A PS controller snapshot, independent of the physical input source.
public struct PSControllerButtons: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let up = PSControllerButtons(rawValue: 1 << 0)
    public static let down = PSControllerButtons(rawValue: 1 << 1)
    public static let left = PSControllerButtons(rawValue: 1 << 2)
    public static let right = PSControllerButtons(rawValue: 1 << 3)
    public static let cross = PSControllerButtons(rawValue: 1 << 4)
    public static let circle = PSControllerButtons(rawValue: 1 << 5)
    public static let square = PSControllerButtons(rawValue: 1 << 6)
    public static let triangle = PSControllerButtons(rawValue: 1 << 7)
    public static let l1 = PSControllerButtons(rawValue: 1 << 8)
    public static let r1 = PSControllerButtons(rawValue: 1 << 9)
    public static let l2 = PSControllerButtons(rawValue: 1 << 10)
    public static let r2 = PSControllerButtons(rawValue: 1 << 11)
    public static let l3 = PSControllerButtons(rawValue: 1 << 12)
    public static let r3 = PSControllerButtons(rawValue: 1 << 13)
    public static let options = PSControllerButtons(rawValue: 1 << 14)
    public static let share = PSControllerButtons(rawValue: 1 << 15)
    public static let ps = PSControllerButtons(rawValue: 1 << 16)
    public static let touchpad = PSControllerButtons(rawValue: 1 << 17)
}

/// One finger contact on the PlayStation touchpad in its native 1919 x 1079 space.
public struct PSTouchPoint: Codable, Hashable, Sendable {
    public var x: UInt16
    public var y: UInt16

    public init(x: UInt16, y: UInt16) {
        self.x = x
        self.y = y
    }
}

/// DualSense motion sample in the coordinate frame expected by PS5 feedback packets.
/// Rotation rate is radians per second in [-30, 30]; acceleration is in G in [-5, 5].
public struct PSMotionState: Codable, Hashable, Sendable {
    public var gyroX: Float
    public var gyroY: Float
    public var gyroZ: Float
    public var accelX: Float
    public var accelY: Float
    public var accelZ: Float
    public var orientationX: Float
    public var orientationY: Float
    public var orientationZ: Float
    public var orientationW: Float

    public init(
        gyroX: Float = 0,
        gyroY: Float = 0,
        gyroZ: Float = 0,
        accelX: Float = 0,
        accelY: Float = 1,
        accelZ: Float = 0,
        orientationX: Float = 0,
        orientationY: Float = 0,
        orientationZ: Float = 0,
        orientationW: Float = 1
    ) {
        self.gyroX = gyroX
        self.gyroY = gyroY
        self.gyroZ = gyroZ
        self.accelX = accelX
        self.accelY = accelY
        self.accelZ = accelZ
        self.orientationX = orientationX
        self.orientationY = orientationY
        self.orientationZ = orientationZ
        self.orientationW = orientationW
    }

    public static let neutral = PSMotionState()
}

public struct PSControllerState: Codable, Hashable, Sendable {
    public var buttons: PSControllerButtons
    /// Stick axes in the range -1...1.
    public var leftStickX: Float
    public var leftStickY: Float
    public var rightStickX: Float
    public var rightStickY: Float
    /// Trigger values in the range 0...1.
    public var leftTrigger: Float
    public var rightTrigger: Float
    public var primaryTouch: PSTouchPoint?
    public var secondaryTouch: PSTouchPoint?
    public var motion: PSMotionState

    public init(
        buttons: PSControllerButtons = [],
        leftStickX: Float = 0,
        leftStickY: Float = 0,
        rightStickX: Float = 0,
        rightStickY: Float = 0,
        leftTrigger: Float = 0,
        rightTrigger: Float = 0,
        primaryTouch: PSTouchPoint? = nil,
        secondaryTouch: PSTouchPoint? = nil,
        motion: PSMotionState = .neutral
    ) {
        self.buttons = buttons
        self.leftStickX = leftStickX
        self.leftStickY = leftStickY
        self.rightStickX = rightStickX
        self.rightStickY = rightStickY
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.primaryTouch = primaryTouch
        self.secondaryTouch = secondaryTouch
        self.motion = motion
    }

    public static let neutral = PSControllerState()
}

/// The common surface KipDeck will use to drive a PlayStation stream.
public protocol PSStreamSessionControlling: AnyObject, Sendable {
    var sessionID: UUID { get }
    var phase: PSStreamPhase { get }
    var statistics: PSStreamStatistics { get }

    func start() async throws
    func stop() async
    func setVideoSink(_ sink: (any PSVideoFrameSink)?)
    func setAudioSink(_ sink: (any PSAudioFrameSink)?)
    func send(_ state: PSControllerState)
}