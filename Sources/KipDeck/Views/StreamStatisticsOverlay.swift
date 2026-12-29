import StreamKit
import SwiftUI

/// Compact in-stream statistics HUD shown at the top-left of the video.
struct StreamStatisticsOverlay: View {
    let statistics: StreamStatistics
    let usesAutomaticQuality: Bool
    @Environment(\.localization) private var l10n

    private struct StatRow {
        let label: String
        let value: String
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            GridRow {
                Text(l10n.t("延迟"))
                    .foregroundStyle(.white.opacity(0.55))

                HStack(spacing: 5) {
                    Circle()
                        .fill(latencyColor)
                        .frame(width: 7, height: 7)

                    Text(latencyText)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }
            }

            Divider()
                .gridCellColumns(2)
                .padding(.vertical, 2)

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
        [
            StatRow(label: l10n.t("分辨率"), value: resolutionText),
            StatRow(label: l10n.statsCodecLabel, value: statistics.codec ?? "—"),
            StatRow(label: l10n.t("帧率"), value: frameRateText),
            StatRow(label: l10n.t("码率"), value: bitrateText),
            StatRow(label: l10n.t("网络"), value: networkText),
            StatRow(label: l10n.t("往返延迟"), value: durationText(statistics.roundTripMs)),
            StatRow(label: l10n.t("解码"), value: durationText(statistics.decodeMs)),
            StatRow(label: l10n.t("抖动缓冲"), value: durationText(statistics.jitterBufferMs)),
            StatRow(label: l10n.t("显示"), value: durationText(statistics.displayMs)),
            StatRow(label: l10n.t("丢包率"), value: packetLossText),
        ]
    }

    private var latencyText: String {
        guard let latency = statistics.estimatedLatencyMs else { return "—" }
        return l10n.f("≈ %@ 毫秒", String(Int(latency.rounded())))
    }

    private var latencyColor: Color {
        guard let latency = statistics.estimatedLatencyMs else {
            return Color.white.opacity(0.35)
        }
        switch latency {
        case ..<50: return Color(red: 0.32, green: 0.85, blue: 0.47)
        case ..<90: return Color(red: 0.96, green: 0.70, blue: 0.28)
        default: return Color(red: 0.94, green: 0.40, blue: 0.34)
        }
    }

    private var resolutionText: String {
        guard let size = statistics.resolution else { return "—" }
        let dimensions = "\(Int(size.width))×\(Int(size.height))"
        return usesAutomaticQuality ? l10n.f("%@ · 自动", dimensions) : dimensions
    }

    private var frameRateText: String {
        guard let fps = statistics.framesPerSecond else { return "—" }
        let input = Int(fps.rounded())
        if let generated = statistics.generatedFramesPerSecond, generated >= 0.5 {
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

    private func durationText(_ milliseconds: Double?) -> String {
        guard let milliseconds else { return "—" }
        return l10n.f("%@ 毫秒", String(Int(milliseconds.rounded())))
    }

    private var networkText: String {
        guard let path = statistics.path else { return "—" }
        var parts: [String] = []

        switch path {
        case .local: parts.append(l10n.t("局域网"))
        case .internet: parts.append(l10n.t("互联网"))
        case .relay: parts.append(l10n.t("中继"))
        }

        if let interface = statistics.interface {
            switch interface {
            case "wifi": parts.append("Wi-Fi")
            case "ethernet": parts.append(l10n.t("以太网"))
            case "cellular": parts.append(l10n.t("蜂窝网络"))
            default: break
            }
        }

        return parts.joined(separator: " · ")
    }
}