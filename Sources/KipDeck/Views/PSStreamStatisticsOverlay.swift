import PSKit
import SwiftUI

/// Compact in-stream statistics HUD for PlayStation Remote Play.
struct PSStreamStatisticsOverlay: View {
    let statistics: PSStreamStatistics
    let generatedFramesPerSecond: Double?
    let displayLatencyMs: Double?
    @Environment(\.localization) private var l10n

    private struct StatRow {
        let label: String
        let value: String
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    Text(row.label)
                        .foregroundStyle(.white.opacity(0.55))

                    Text(row.value)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }
        }
        .font(.system(size: 11))
        .fixedSize()
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.18))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .environment(\.colorScheme, .dark)
    }

    private var rows: [StatRow] {
        var rows = [
            StatRow(label: l10n.t("分辨率"), value: resolutionText),
            StatRow(label: l10n.statsCodecLabel, value: statistics.codec ?? "—"),
            StatRow(label: l10n.t("帧率"), value: frameRateText),
            StatRow(label: l10n.t("码率"), value: bitrateText),
            StatRow(label: l10n.t("解码"), value: durationText(statistics.decodeLatencyMs)),
            StatRow(label: l10n.t("显示"), value: durationText(displayLatencyMs)),
            StatRow(label: l10n.t("丢包率"), value: packetLossText),
        ]
        if statistics.audioCodec != nil || statistics.audioSampleRate != nil {
            rows.append(StatRow(label: l10n.t("音频"), value: audioFormatText))
            rows.append(StatRow(label: l10n.t("音频码率"), value: audioBitrateText))
            rows.append(StatRow(label: l10n.t("音频延迟"), value: durationText(statistics.audioLatencyMs)))
            rows.append(StatRow(label: l10n.t("音频补偿"), value: audioConcealedText))
        }
        return rows
    }

    private var resolutionText: String {
        guard let width = statistics.width, let height = statistics.height else { return "—" }
        return "\(width)×\(height)"
    }

    private var frameRateText: String {
        guard let fps = statistics.framesPerSecond else { return "—" }
        let input = Int(fps.rounded())
        if let generated = generatedFramesPerSecond, generated >= 0.5 {
            let output = Int((fps + generated).rounded())
            return "\(input) → \(output) fps"
        }
        return "\(input) fps"
    }

    private var bitrateText: String {
        guard let bitrate = statistics.bitrateMbps else { return "—" }
        return String(format: "%.1f Mbps", bitrate)
    }

    private var packetLossText: String {
        guard let loss = statistics.packetLossPercent else { return "—" }
        return String(format: "%.1f%%", loss)
    }

    private var audioFormatText: String {
        var parts: [String] = []
        if let codec = statistics.audioCodec, !codec.isEmpty {
            parts.append(codec)
        }
        if let rate = statistics.audioSampleRate, rate > 0 {
            if rate % 1000 == 0 {
                parts.append("\(rate / 1000) kHz")
            } else {
                parts.append(String(format: "%.1f kHz", Double(rate) / 1000))
            }
        }
        if let channels = statistics.audioChannels, channels > 0 {
            parts.append("\(channels) ch")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private var audioBitrateText: String {
        guard let bitrate = statistics.audioBitrateMbps else { return "—" }
        if bitrate < 1 {
            return String(format: "%.0f kbps", bitrate * 1000)
        }
        return String(format: "%.2f Mbps", bitrate)
    }

    private var audioConcealedText: String {
        guard let concealed = statistics.audioConcealedFrames else { return "—" }
        return l10n.f("%@ 帧", String(concealed))
    }

    private func durationText(_ milliseconds: Double?) -> String {
        guard let milliseconds else { return "—" }
        return l10n.f("%@ 毫秒", String(Int(milliseconds.rounded())))
    }
}
