import StreamKit
import SwiftUI

struct RootView: View {
    /// Main window width that fits exactly two fixed-width console cards and equal
    /// left/right padding: sidebar (226) + divider (1) + 2 × padding (34) + 2 cards + spacing (16).
    private static let mainWindowWidthForTwoCards: CGFloat =
        226 + 1 + 34 * 2 + ConsoleCard.width * 2 + 16

    @Environment(AppModel.self) private var model
    @State private var windowState = WindowConfigurationState()

    var body: some View {
        content
            .environment(\.localization, localization)
            .environment(\.locale, localization.locale)
            .frame(
                minWidth: Self.mainWindowWidthForTwoCards,
                maxWidth: .infinity,
                minHeight: 660,
                maxHeight: .infinity
            )
            .background(Color.appBackground)
            .background(
                WindowAccessor(key: "main") { window in
                    configure(window)
                }
            )
            .onAppear {
                applyAppearance()
                model.syncControllerTesterLanguage()
                model.syncAchievementWindowsLanguage()
            }
            .onChange(of: model.settings.theme) { _, _ in
                applyAppearance()
            }
            .onChange(of: model.settings.language) { _, _ in
                model.syncControllerTesterLanguage()
                model.syncAchievementWindowsLanguage()
            }
    }

    private var localization: AppLocalization {
        AppLocalization(language: model.settings.language.resolved)
    }

    private var nsAppearance: NSAppearance? {
        switch model.settings.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    private func applyAppearance() {
        // Drive appearance through AppKit so switching back to "follow system"
        // (nil appearance) takes effect immediately instead of waiting for reactivation.
        let appearance = nsAppearance
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
            window.invalidateShadow()
        }
    }

    @ViewBuilder
    private var content: some View {
        #if DEBUG
        if let stage = debugConnectingStage {
            ZStack {
                Color.black
                StreamConnectingOverlay(
                    consoleName: "XBOX Series X",
                    phase: .connecting,
                    startupStage: stage,
                    onCancel: {}
                )
            }
        } else {
            routeContent
        }
        #else
        routeContent
        #endif
    }

    @ViewBuilder
    private var routeContent: some View {
        switch model.route {
        case .loading:
            LaunchView()
        case .signedOut:
            LoginView()
        case .playStationPairing:
            PSPairingView()
        case .signedIn:
            MainView()
                .allowsHitTesting(!model.hasActiveStream)
                .overlay {
                    if model.hasActiveStream {
                        ActiveStreamCover()
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.16), value: model.hasActiveStream)
        }
    }

    #if DEBUG
    private var debugConnectingStage: StreamStartupStage? {
        guard let raw = ProcessInfo.processInfo.environment["KIPDECK_MOCK_CONNECTING_STAGE"] else {
            return nil
        }
        return StreamStartupStage(rawValue: raw)
    }
    #endif

    private func configure(_ window: NSWindow) {
        // Keep the app-level appearance (and therefore system chrome) in sync with settings.
        applyAppearance()
        window.styleMask.insert(.resizable)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMaxSize = NSSize(width: 16000, height: 16000)
        window.title = AppConfig.displayName
        window.contentMinSize = NSSize(width: Self.mainWindowWidthForTwoCards, height: 660)
        setContentSizePreservingTopLeft(window, NSSize(width: Self.mainWindowWidthForTwoCards, height: 720))

        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            centerOnPrimaryDisplay(window)
            return
        }
        #endif
        if !windowState.hasCentered {
            windowState.hasCentered = true
            window.center()
        }
    }

    private func setContentSizePreservingTopLeft(_ window: NSWindow, _ size: NSSize) {
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        window.setContentSize(size)
        let newFrame = window.frame
        window.setFrameOrigin(NSPoint(x: topLeft.x, y: topLeft.y - newFrame.height))
    }

    /// Mock UI previews should open on the primary display (the one holding the menu bar),
    /// so they do not cover whatever app is currently active on another display.
    private func centerOnPrimaryDisplay(_ window: NSWindow) {
        guard let screen = NSScreen.screens.first else {
            window.center()
            return
        }

        let visible = screen.visibleFrame
        let size = window.frame.size
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2
        )
        window.setFrameOrigin(origin)
    }
}

@MainActor
final class WindowConfigurationState {
    var hasCentered = false
}

struct LaunchView: View {
    var body: some View {
        ZStack {
            Color.appBackground
            VStack(spacing: 18) {
                AppGlyph(size: 72)
                ProgressView()
                    .controlSize(.small)
            }
        }
    }
}


/// Blocks the main window while a stream has its own dedicated window.
/// The only action available here is returning to that stream window.
private struct ActiveStreamCover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
            Color.appBackground.opacity(0.35)

            Button {
                model.focusStreamWindow()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.square")
                    Text(l10n.t("回到串流窗口"))
                }
                .font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(Color.appGreen)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
    }
}
