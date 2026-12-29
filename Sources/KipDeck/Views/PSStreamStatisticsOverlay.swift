import PSKit
import SwiftUI

/// Compact in-stream statistics HUD for PlayStation Remote Play.
struct PSStreamStatisticsOverlay: View {
    let statistics: PSStreamStatistics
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
        [
            StatRow(label: l10n.t("分辨率"), value: resolutionText),
            StatRow(label: l10n.t("帧率"), value: frameRateText),
            StatRow(label: l10n.t("码率"), value: bitrateText),
        ]
    }

    private var resolutionText: String {
        guard let width = statistics.width, let height = statistics.height else { return "—" }
        return "\(width)×\(height)"
    }

    private var frameRateText: String {
        guard let fps = statistics.framesPerSecond else { return "—" }
        return "\(Int(fps.rounded())) fps"
    }

    private var bitrateText: String {
        guard let bitrate = statistics.bitrateMbps else { return "—" }
        return String(format: "%.1f Mbps", bitrate)
    }
}
