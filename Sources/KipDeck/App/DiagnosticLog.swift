import Foundation
import StreamKit
import VideoToolbox

/// Lightweight rolling application log. Messages are sanitized before being
/// written so the on-disk log stays safe to attach to a bug report.
enum DiagnosticLog {
    private static let lock = NSLock()
    private static let maxFileSize = 2 * 1024 * 1024

    static var fileURL: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library")
        return library.appendingPathComponent("Logs/KipDeck/diagnostics.log")
    }

    static func log(_ message: String) {
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let line = "[\(timestamp)] \(DiagnosticSanitizer.sanitize(message))\n"
        guard let data = line.data(using: .utf8) else { return }

        lock.lock()
        defer { lock.unlock() }

        let fileManager = FileManager.default
        let url = fileURL
        let directory = url.deletingLastPathComponent()
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)

        if let attributes = try? fileManager.attributesOfItem(atPath: url.path),
            let size = attributes[.size] as? NSNumber,
            size.intValue > maxFileSize
        {
            let backup = url.appendingPathExtension("1")
            try? fileManager.removeItem(at: backup)
            try? fileManager.moveItem(at: url, to: backup)
        }

        if fileManager.fileExists(atPath: url.path) {
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }
}

@MainActor
enum DiagnosticLogExporter {
    private static let maxLogBytes = 512 * 1024
    private static let maxLogLines = 4000

    static func defaultFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "KipDeck-Diagnostics-\(formatter.string(from: Date())).txt"
    }

    static func writeReport(to url: URL, model: AppModel) throws {
        let report = makeReport(model: model)
        guard let data = report.data(using: .utf8) else {
            throw CocoaError(.fileWriteInapplicableStringEncoding)
        }
        try data.write(to: url, options: .atomic)
    }

    static func makeReport(model: AppModel) -> String {
        var sections: [String] = []
        sections.append(headerSection(model: model))
        sections.append(settingsSection(model.settings))
        sections.append(logSection(title: "Application log", url: DiagnosticLog.fileURL))
        sections.append(logSection(title: "PlayStation protocol log", url: URL(fileURLWithPath: "/tmp/kipdeck-ps-debug.log")))
        sections.append(logSection(title: "PSN hole-punch log", url: URL(fileURLWithPath: "/tmp/kipdeck-holepunch.log")))
        sections.append(
            """
            === Sanitization ===
            Sensitive values are removed or replaced with markers such as <redacted>, <ip>, <mac>,
            <email>, <host>, <hex>, <base64>, <uuid>, <id>, and <user> before export.
            Account names, console names, pairing keys, tokens, and network addresses are not included.
            """
        )
        return sections.joined(separator: "\n\n") + "\n"
    }

    private static func headerSection(model: AppModel) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? AppConfig.version
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let architecture: String
        #if arch(arm64)
        architecture = "arm64"
        #elseif arch(x86_64)
        architecture = "x86_64"
        #else
        architecture = "unknown"
        #endif

        let route: String
        switch model.route {
        case .loading: route = "loading"
        case .signedOut: route = "signedOut"
        case .signedIn: route = "signedIn"
        case .playStationPairing: route = "playStationPairing"
        }

        let activeStream: String
        if model.streamSession != nil {
            activeStream = "xbox"
        } else if model.psStreamPlayback != nil {
            activeStream = "playstation"
        } else {
            activeStream = "none"
        }

        return
            """
            KipDeck Diagnostic Report
            Generated: \(ISO8601DateFormatter().string(from: Date()))
            App: \(AppConfig.displayName) \(version) (build \(build))
            Bundle ID: \(AppConfig.bundleIdentifier)
            macOS: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
            Architecture: \(architecture)
            Route: \(route)
            Xbox accounts: \(model.savedAccounts.count); Xbox consoles: \(model.consoles.count)
            PlayStation accounts: \(model.psSavedAccounts.count); PlayStation consoles: \(model.psConsoles.count)
            Active stream: \(activeStream)
            HDR display available: \(HDRDisplaySupport.anyScreenSupportsHDR)
            Frame generation supported: \(FrameGenerationSupport.isSupported)
            HEVC hardware decode supported: \(VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC))
            """
    }

    private static func settingsSection(_ settings: SettingsStore) -> String {
        let audioOutput = settings.playStationAudioOutputDeviceUID.isEmpty ? "systemDefault" : "custom"
        return
            """
            === Settings ===
            language=\(settings.language.rawValue)
            theme=\(settings.theme.rawValue)
            disconnectOnQuit=\(settings.disconnectOnQuit)
            rumbleEnabled=\(settings.rumbleEnabled)
            keyboardMappingEnabled=\(settings.keyboardMappingEnabled)
            keyboardKeyBindingCount=\(settings.keyboardKeyBindings.count)
            metalFXUpscaling=\(settings.metalFXUpscalingEnabled)
            frameGeneration=\(settings.frameGenerationEnabled)
            sharpening=\(String(format: "%.2f", settings.sharpening))
            hdrToneMapping=\(settings.hdrToneMappingEnabled)
            xboxPowerOnWhenStreaming=\(settings.xboxPowerOnWhenStreaming)
            xbox.defaultQuality=\(settings.xboxDefaultQuality.rawValue)
            xbox.maxBitrateKbps=\(settings.xboxMaxBitrate.maxBitrateKbps)
            xbox.codecPreference=\(settings.xboxCodecPreference.rawValue)
            xbox.resolvedCodec=\(String(describing: settings.xboxCodecPreference.streamPreference))
            playStation.defaultQuality=\(settings.playStationDefaultQuality.rawValue)
            playStation.maxBitrateKbps=\(settings.playStationMaxBitrate.maxBitrateKbps)
            playStation.codecPreference=\(settings.playStationCodecPreference.rawValue)
            playStation.resolvedCodec=\(String(describing: settings.resolvedPlayStationVideoCodec))
            playStation.hdrEnabled=\(settings.playStationHDREnabled)
            playStation.hdrToneMapping=\(settings.playStationHDRToneMappingEnabled)
            playStation.volume=\(String(format: "%.2f", settings.playStationVolume))
            playStation.audioOutput=\(audioOutput)
            """
    }

    private static func logSection(title: String, url: URL) -> String {
        guard let (data, wasTruncated) = readTail(of: url, maxBytes: maxLogBytes) else {
            return "=== \(title) ===\n(no log file)"
        }
        guard !data.isEmpty else {
            return "=== \(title) ===\n(log file is empty)"
        }

        let raw = String(decoding: data, as: UTF8.self)
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        let lineWasTruncated = lines.count > maxLogLines
        let recent = lineWasTruncated ? lines.suffix(maxLogLines).joined(separator: "\n") : raw
        let sanitized = DiagnosticSanitizer.sanitize(recent)

        var notes: [String] = []
        if wasTruncated { notes.append("truncated to last \(maxLogBytes / 1024) KB") }
        if lineWasTruncated { notes.append("truncated to last \(maxLogLines) lines") }
        let noteLine = notes.isEmpty ? "" : "(\(notes.joined(separator: ", ")))\n"
        return "=== \(title) ===\n\(noteLine)\(sanitized)"
    }

    private static func readTail(of url: URL, maxBytes: Int) -> (Data, Bool)? {
        guard FileManager.default.fileExists(atPath: url.path),
            let handle = try? FileHandle(forReadingFrom: url)
        else {
            return nil
        }
        defer { try? handle.close() }

        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        var data = (try? handle.readToEnd()) ?? Data()

        if start > 0, let newline = data.firstIndex(of: 0x0A) {
            data.removeSubrange(data.startIndex...newline)
        }
        return (data, start > 0)
    }
}