import AppKit

/// Detects HDR-capable displays through their potential Extended Dynamic Range headroom.
@MainActor
enum HDRDisplaySupport {
    static func supportsHDR(_ screen: NSScreen?) -> Bool {
        guard let screen else { return false }
        return screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1.0
    }

    static var anyScreenSupportsHDR: Bool {
        NSScreen.screens.contains { supportsHDR($0) }
    }
}
