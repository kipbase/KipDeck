import CoreMedia
import CoreVideo
import Foundation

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

    public init(
        width: Int? = nil,
        height: Int? = nil,
        framesPerSecond: Double? = nil,
        bitrateMbps: Double? = nil,
        networkLatencyMs: Double? = nil,
        decodeLatencyMs: Double? = nil,
        packetsLost: Int? = nil,
        framesDropped: Int? = nil
    ) {
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
        self.bitrateMbps = bitrateMbps
        self.networkLatencyMs = networkLatencyMs
        self.decodeLatencyMs = decodeLatencyMs
        self.packetsLost = packetsLost
        self.framesDropped = framesDropped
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

    public init(
        buttons: PSControllerButtons = [],
        leftStickX: Float = 0,
        leftStickY: Float = 0,
        rightStickX: Float = 0,
        rightStickY: Float = 0,
        leftTrigger: Float = 0,
        rightTrigger: Float = 0
    ) {
        self.buttons = buttons
        self.leftStickX = leftStickX
        self.leftStickY = leftStickY
        self.rightStickX = rightStickX
        self.rightStickY = rightStickY
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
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