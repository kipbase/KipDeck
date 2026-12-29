import Foundation
import Observation
import StreamKit
import VideoToolbox
import XboxKit

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case simplifiedChinese = "zh-Hans"

    var id: String { rawValue }
    var title: String { "简体中文" }
}

enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case light
    case dark
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "明亮"
        case .dark: "暗黑"
        }
    }
}

enum StreamingPlatform: String, CaseIterable, Identifiable, Sendable {
    case xbox = "XBOX"
    case playstation = "PlayStation"

    var id: String { rawValue }
    var title: String { rawValue }
}

/// The resolutions exposed in the settings UI.
enum ConsoleQualityOption: String, CaseIterable, Identifiable, Sendable {
    case p720 = "720p"
    case p1080 = "1080p"
    case p1440 = "1440p"
    case automatic = "automatic"

    var id: String { rawValue }

    var title: String {
        self == .automatic ? "自动" : rawValue
    }

    /// Quality requested from the streaming service. Automatic asks for 1080p
    /// and leaves the final resolution up to the console.
    var streamQuality: StreamQuality {
        switch self {
        case .automatic: .high
        case .p720: .standard
        case .p1080: .high
        case .p1440: .highest
        }
    }

    var isResolutionFixed: Bool {
        self != .automatic
    }
}

/// Preferred video codec for XBOX Remote Play.
enum XboxCodecPreference: String, CaseIterable, Identifiable, Sendable {
    case h264 = "h264"
    case h265 = "h265"
    case automatic = "automatic"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .h264: "H264"
        case .h265: "H265"
        case .automatic: "自动"
        }
    }

    /// Automatic uses H265 only when this Mac can decode HEVC in hardware.
    var streamPreference: StreamCodecPreference {
        switch self {
        case .h264: .h264
        case .h265: .h265
        case .automatic:
            VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) ? .h265 : .h264
        }
    }
}

/// Maximum video bitrate choices exposed in the settings UI.
enum ConsoleBitrateOption: Int, CaseIterable, Identifiable, Sendable {
    case automatic = 0
    case mbps10 = 10
    case mbps20 = 20
    case mbps30 = 30
    case mbps40 = 40
    case mbps60 = 60
    case mbps80 = 80

    var id: Int { rawValue }

    var title: String {
        self == .automatic ? "自动" : "\(rawValue) Mbps"
    }

    /// `nil` lets the host decide the bitrate.
    var maxBitrateKbps: Int? {
        self == .automatic ? nil : rawValue * 1000
    }
}

/// Preset sharpening levels used by the in-stream picture menu.
enum SharpeningLevel: Double, CaseIterable, Identifiable, Sendable {
    case off = 0
    case low = 0.3
    case medium = 0.6
    case high = 1

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .off: "关闭"
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        }
    }

    init(strength: Double) {
        let nearest = Self.allCases.min {
            abs($0.rawValue - strength) < abs($1.rawValue - strength)
        }
        self = nearest ?? .off
    }
}

/// Runtime support check for VideoToolbox low-latency frame interpolation.
enum FrameGenerationSupport {
    static var isSupported: Bool {
        VTLowLatencyFrameInterpolationConfiguration.isSupported
    }
}

@MainActor
@Observable
final class SettingsStore {
    @ObservationIgnored private let defaults: UserDefaults

    var xboxDefaultQuality: ConsoleQualityOption {
        didSet { defaults.set(xboxDefaultQuality.rawValue, forKey: Keys.xboxDefaultQuality) }
    }

    var playStationDefaultQuality: ConsoleQualityOption {
        didSet { defaults.set(playStationDefaultQuality.rawValue, forKey: Keys.playStationDefaultQuality) }
    }

    func defaultQuality(for platform: StreamingPlatform) -> ConsoleQualityOption {
        switch platform {
        case .xbox: xboxDefaultQuality
        case .playstation: playStationDefaultQuality
        }
    }

    var xboxMaxBitrate: ConsoleBitrateOption {
        didSet { defaults.set(xboxMaxBitrate.rawValue, forKey: Keys.xboxMaxBitrate) }
    }

    /// Video codec preference for XBOX Remote Play; automatic prefers H265 when hardware HEVC decode is available.
    var xboxCodecPreference: XboxCodecPreference {
        didSet { defaults.set(xboxCodecPreference.rawValue, forKey: Keys.xboxCodecPreference) }
    }

    var metalFXUpscalingEnabled: Bool {
        didSet { defaults.set(metalFXUpscalingEnabled, forKey: Keys.metalFXUpscaling) }
    }

    /// Client-side frame interpolation (experimental), currently mapped to both 30→60 and 60→120.
    var frameGenerationEnabled: Bool {
        didSet { defaults.set(frameGenerationEnabled, forKey: Keys.frameGeneration) }
    }

    /// Fully powers on the XBOX before streaming instead of streaming from Connected Standby.
    var xboxPowerOnWhenStreaming: Bool {
        didSet { defaults.set(xboxPowerOnWhenStreaming, forKey: Keys.xboxPowerOnWhenStreaming) }
    }

    /// Local sharpening strength, 0 (off) to 1 (high). Defaults to Starfold's
    /// low preset (0.3) just like its picture-enhancement defaults.
    var sharpening: Double {
        didSet { defaults.set(sharpening, forKey: Keys.sharpening) }
    }

    /// Maps the SDR stream into the display's HDR brightness range.
    /// Defaults to off, matching Starfold's picture settings.
    var hdrToneMappingEnabled: Bool {
        didSet { defaults.set(hdrToneMappingEnabled, forKey: Keys.hdrToneMapping) }
    }

    var hideCursor: Bool {
        didSet { defaults.set(hideCursor, forKey: Keys.hideCursor) }
    }

    var disconnectOnQuit: Bool {
        didSet { defaults.set(disconnectOnQuit, forKey: Keys.disconnectOnQuit) }
    }

    var rumbleEnabled: Bool {
        didSet { defaults.set(rumbleEnabled, forKey: Keys.rumbleEnabled) }
    }

    /// Lets keyboard keys act as a virtual gamepad while streaming.
    var keyboardMappingEnabled: Bool {
        didSet { defaults.set(keyboardMappingEnabled, forKey: Keys.keyboardMappingEnabled) }
    }

    /// Editable keyboard-to-gamepad bindings.
    var keyboardKeyBindings: [KeyboardKeyBinding] {
        didSet {
            if let data = try? JSONEncoder().encode(keyboardKeyBindings) {
                defaults.set(data, forKey: Keys.keyboardKeyBindings)
            }
        }
    }

    var language: AppLanguage {
        didSet { defaults.set(language.rawValue, forKey: Keys.language) }
    }

    var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    // MARK: - Defaults and change tracking

    static let defaultLanguage: AppLanguage = .simplifiedChinese
    static let defaultTheme: AppTheme = .system
    static let defaultHideCursor = false
    static let defaultDisconnectOnQuit = true
    static let defaultMetalFXUpscaling = true
    static let defaultFrameGeneration = false
    static let defaultXboxPowerOnWhenStreaming = false
    static let defaultSharpening = 0.3
    static let defaultHDRToneMapping = false
    static let defaultXboxQuality: ConsoleQualityOption = .automatic
    static let defaultPlayStationQuality: ConsoleQualityOption = .automatic
    static let defaultXboxMaxBitrate: ConsoleBitrateOption = .automatic
    static let defaultXboxCodecPreference: XboxCodecPreference = .automatic
    static let defaultRumble = true
    static let defaultKeyboardMappingEnabled = true
    static let defaultKeyboardKeyBindings = [KeyboardKeyBinding].kipDeckDefaults

    var isLanguageModified: Bool { language != Self.defaultLanguage }
    var isThemeModified: Bool { theme != Self.defaultTheme }
    var isHideCursorModified: Bool { hideCursor != Self.defaultHideCursor }
    var isDisconnectOnQuitModified: Bool { disconnectOnQuit != Self.defaultDisconnectOnQuit }
    var isMetalFXUpscalingModified: Bool { metalFXUpscalingEnabled != Self.defaultMetalFXUpscaling }
    var isFrameGenerationModified: Bool { frameGenerationEnabled != Self.defaultFrameGeneration }
    var isXboxPowerOnWhenStreamingModified: Bool {
        xboxPowerOnWhenStreaming != Self.defaultXboxPowerOnWhenStreaming
    }
    var isSharpeningModified: Bool { abs(sharpening - Self.defaultSharpening) > 0.0001 }
    var isHDRToneMappingModified: Bool { hdrToneMappingEnabled != Self.defaultHDRToneMapping }
    var isXboxQualityModified: Bool { xboxDefaultQuality != Self.defaultXboxQuality }
    var isPlayStationQualityModified: Bool { playStationDefaultQuality != Self.defaultPlayStationQuality }
    var isXboxMaxBitrateModified: Bool { xboxMaxBitrate != Self.defaultXboxMaxBitrate }
    var isXboxCodecPreferenceModified: Bool { xboxCodecPreference != Self.defaultXboxCodecPreference }
    var isRumbleModified: Bool { rumbleEnabled != Self.defaultRumble }
    var isKeyboardMappingModified: Bool {
        keyboardMappingEnabled != Self.defaultKeyboardMappingEnabled
            || keyboardKeyBindings != Self.defaultKeyboardKeyBindings
    }

    // MARK: - Page resets

    /// Resets only the settings shown on the general page.
    func resetGeneralDefaults() {
        language = Self.defaultLanguage
        theme = Self.defaultTheme
        hideCursor = Self.defaultHideCursor
        disconnectOnQuit = Self.defaultDisconnectOnQuit
    }

    /// Resets only the settings shown on the streaming page.
    func resetStreamingDefaults() {
        metalFXUpscalingEnabled = Self.defaultMetalFXUpscaling
        frameGenerationEnabled = Self.defaultFrameGeneration
        xboxPowerOnWhenStreaming = Self.defaultXboxPowerOnWhenStreaming
        sharpening = Self.defaultSharpening
        hdrToneMappingEnabled = Self.defaultHDRToneMapping
        xboxDefaultQuality = Self.defaultXboxQuality
        playStationDefaultQuality = Self.defaultPlayStationQuality
        xboxMaxBitrate = Self.defaultXboxMaxBitrate
        xboxCodecPreference = Self.defaultXboxCodecPreference
    }

    /// Resets only the settings shown on the controller page.
    func resetControllerDefaults() {
        rumbleEnabled = Self.defaultRumble
        keyboardMappingEnabled = Self.defaultKeyboardMappingEnabled
        keyboardKeyBindings = Self.defaultKeyboardKeyBindings
    }

    /// Stable per-install identifier sent to the streaming service.
    let clientAppInstallID: UUID

    private enum Keys {
        static let xboxDefaultQuality = "settings.xbox.defaultQuality.v2"
        static let playStationDefaultQuality = "settings.playStation.defaultQuality.v2"
        static let xboxMaxBitrate = "settings.xbox.maxBitrate"
        static let xboxCodecPreference = "settings.xbox.codecPreference"
        static let metalFXUpscaling = "settings.metalFXUpscaling"
        static let frameGeneration = "settings.frameGeneration"
        static let xboxPowerOnWhenStreaming = "settings.xbox.powerOnWhenStreaming"
        static let sharpening = "settings.sharpening"
        static let hdrToneMapping = "settings.hdrToneMapping"
        static let hideCursor = "settings.hideCursor"
        static let disconnectOnQuit = "settings.disconnectOnQuit"
        static let rumbleEnabled = "settings.rumbleEnabled"
        static let keyboardMappingEnabled = "settings.keyboardMappingEnabled"
        static let keyboardKeyBindings = "settings.keyboardKeyBindings"
        static let language = "settings.language"
        static let theme = "settings.theme"
        static let clientAppInstallID = "settings.clientAppInstallID"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        defaults.register(defaults: [
            Keys.xboxDefaultQuality: Self.defaultXboxQuality.rawValue,
            Keys.playStationDefaultQuality: Self.defaultPlayStationQuality.rawValue,
            Keys.xboxMaxBitrate: Self.defaultXboxMaxBitrate.rawValue,
            Keys.xboxCodecPreference: Self.defaultXboxCodecPreference.rawValue,
            Keys.metalFXUpscaling: Self.defaultMetalFXUpscaling,
            Keys.frameGeneration: Self.defaultFrameGeneration,
            Keys.xboxPowerOnWhenStreaming: Self.defaultXboxPowerOnWhenStreaming,
            Keys.sharpening: Self.defaultSharpening,
            Keys.hdrToneMapping: Self.defaultHDRToneMapping,
            Keys.hideCursor: Self.defaultHideCursor,
            Keys.disconnectOnQuit: Self.defaultDisconnectOnQuit,
            Keys.rumbleEnabled: Self.defaultRumble,
            Keys.keyboardMappingEnabled: Self.defaultKeyboardMappingEnabled,
            Keys.language: Self.defaultLanguage.rawValue,
            Keys.theme: Self.defaultTheme.rawValue,
        ])

        xboxDefaultQuality =
            ConsoleQualityOption(rawValue: defaults.string(forKey: Keys.xboxDefaultQuality) ?? "")
            ?? .automatic
        playStationDefaultQuality =
            ConsoleQualityOption(rawValue: defaults.string(forKey: Keys.playStationDefaultQuality) ?? "")
            ?? .automatic
        xboxMaxBitrate =
            ConsoleBitrateOption(rawValue: defaults.integer(forKey: Keys.xboxMaxBitrate))
            ?? .automatic
        xboxCodecPreference =
            XboxCodecPreference(rawValue: defaults.string(forKey: Keys.xboxCodecPreference) ?? "")
            ?? .automatic
        metalFXUpscalingEnabled = defaults.bool(forKey: Keys.metalFXUpscaling)
        frameGenerationEnabled = defaults.bool(forKey: Keys.frameGeneration)
        xboxPowerOnWhenStreaming = defaults.bool(forKey: Keys.xboxPowerOnWhenStreaming)
        sharpening = defaults.double(forKey: Keys.sharpening)
        hdrToneMappingEnabled = defaults.bool(forKey: Keys.hdrToneMapping)
        hideCursor = defaults.bool(forKey: Keys.hideCursor)
        disconnectOnQuit = defaults.bool(forKey: Keys.disconnectOnQuit)
        rumbleEnabled = defaults.bool(forKey: Keys.rumbleEnabled)
        keyboardMappingEnabled = defaults.bool(forKey: Keys.keyboardMappingEnabled)
        if let data = defaults.data(forKey: Keys.keyboardKeyBindings),
           let saved = try? JSONDecoder().decode([KeyboardKeyBinding].self, from: data),
           !saved.isEmpty
        {
            keyboardKeyBindings = saved
        } else {
            keyboardKeyBindings = Self.defaultKeyboardKeyBindings
        }
        language =
            AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "")
            ?? .simplifiedChinese
        theme =
            AppTheme(rawValue: defaults.string(forKey: Keys.theme) ?? "")
            ?? .system

        if let raw = defaults.string(forKey: Keys.clientAppInstallID), let existing = UUID(uuidString: raw) {
            clientAppInstallID = existing
        } else {
            let created = UUID()
            defaults.set(created.uuidString, forKey: Keys.clientAppInstallID)
            clientAppInstallID = created
        }
    }
}