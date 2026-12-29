import StreamKit
import SwiftUI

struct RootView: View {
    /// Main window width that fits exactly two fixed-width console cards and equal
    /// left/right padding: sidebar (226) + divider (1) + 2 × padding (34) + 2 cards + spacing (16).
    private static let mainWindowWidthForTwoCards: CGFloat =
        226 + 1 + 34 * 2 + ConsoleCard.width * 2 + 16

    @Environment(AppModel.self) private var model
    @State private var aspectDelegate = AspectRatioWindowDelegate()
    @State private var windowState = WindowConfigurationState()

    var body: some View {
        content
            .environment(\.localization, localization)
            .environment(\.locale, localization.locale)
            .frame(
                minWidth: minWindowSize.width,
                maxWidth: .infinity,
                minHeight: minWindowSize.height,
                maxHeight: .infinity
            )
            .background(Color.appBackground)
            .background(
                WindowAccessor(key: windowKey) { window in
                    configure(window)
                }
            )
            .onAppear {
                applyAppearance()
            }
            .onChange(of: model.settings.theme) { _, _ in
                applyAppearance()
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

    private var minWindowSize: CGSize {
        (model.streamSession == nil && model.psStreamPlayback == nil)
            ? CGSize(width: Self.mainWindowWidthForTwoCards, height: 660)
            : CGSize(width: 960, height: 540)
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
            if let session = model.streamSession {
                StreamView(session: session)
            } else if let playback = model.psStreamPlayback {
                PSStreamView(playback: playback)
            } else {
                MainView()
            }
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

    private var windowKey: String {
        if let session = model.streamSession {
            return "stream-\(session.console.id)"
        }
        if let playback = model.psStreamPlayback {
            return "ps-stream-\(playback.console.id)"
        }
        return "main"
    }

    private func configure(_ window: NSWindow) {
        // Keep the app-level appearance (and therefore system chrome) in sync with settings.
        applyAppearance()
        window.styleMask.insert(.resizable)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.contentMaxSize = NSSize(width: 16000, height: 16000)

        if let session = model.streamSession {
            window.title = session.console.name
            window.contentMinSize = NSSize(width: 960, height: 540)
            installAspectDelegate(on: window)
            aspectDelegate.aspectRatio = 16.0 / 9.0
            // SwiftUI's Window uses a full-size content view, so `setContentSize`
            // includes the titlebar. Add the titlebar chrome back to keep the
            // visible video area at exactly 16:9.
            let chromeHeight = max(0, window.frame.height - window.contentLayoutRect.height)
            setContentSizePreservingTopLeft(window, NSSize(width: 1152, height: 648 + chromeHeight))
        } else if let playback = model.psStreamPlayback {
            window.title = playback.console.name
            window.contentMinSize = NSSize(width: 960, height: 540)
            installAspectDelegate(on: window)
            aspectDelegate.aspectRatio = 16.0 / 9.0
            let chromeHeight = max(0, window.frame.height - window.contentLayoutRect.height)
            setContentSizePreservingTopLeft(window, NSSize(width: 1152, height: 648 + chromeHeight))
        } else {
            window.title = AppConfig.displayName
            aspectDelegate.aspectRatio = nil
            window.contentMinSize = NSSize(width: Self.mainWindowWidthForTwoCards, height: 660)
            setContentSizePreservingTopLeft(window, NSSize(width: Self.mainWindowWidthForTwoCards, height: 720))
        }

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

    private func installAspectDelegate(on window: NSWindow) {
        guard window.delegate !== aspectDelegate else { return }
        aspectDelegate.originalDelegate = window.delegate
        window.delegate = aspectDelegate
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

/// Keeps a window's content area at a locked aspect ratio while a stream is active.
/// Uses `windowWillResize` instead of `contentAspectRatio` so returning to the main
/// window can restore free resizing without hitting the macOS 26 aspect-ratio lock bug.
@MainActor
final class AspectRatioWindowDelegate: NSObject, NSWindowDelegate {
    var aspectRatio: CGFloat?
    weak var originalDelegate: NSWindowDelegate?

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        guard let aspectRatio, aspectRatio > 0 else {
            return originalDelegate?.windowWillResize?(sender, to: frameSize) ?? frameSize
        }

        // `contentRect(forFrameRect:)` equals the full frame for SwiftUI's
        // full-size-content windows. Use the visible layout rect (which excludes
        // the titlebar) to measure the actual video area instead.
        let currentLayout = sender.contentLayoutRect
        let chromeWidth = max(0, sender.frame.width - currentLayout.width)
        let chromeHeight = max(0, sender.frame.height - currentLayout.height)
        let proposedVisibleWidth = max(1, frameSize.width - chromeWidth)
        let proposedVisibleHeight = max(1, frameSize.height - chromeHeight)

        var contentWidth: CGFloat
        var contentHeight: CGFloat

        // Drive from width whenever the drag changes width. Only fall back to
        // height when the user is dragging a purely vertical edge. Switching
        // based on which delta is larger causes frame sizes to alternate
        // between two values during diagonal corner drags.
        if abs(proposedVisibleWidth - currentLayout.width) >= 0.5 {
            contentWidth = proposedVisibleWidth
            contentHeight = contentWidth / aspectRatio
        } else {
            contentHeight = proposedVisibleHeight
            contentWidth = contentHeight * aspectRatio
        }

        let minimum = sender.contentMinSize
        if contentWidth < minimum.width {
            contentWidth = minimum.width
            contentHeight = contentWidth / aspectRatio
        }
        if contentHeight < minimum.height {
            contentHeight = minimum.height
            contentWidth = contentHeight * aspectRatio
        }

        return NSSize(
            width: contentWidth + chromeWidth,
            height: contentHeight + chromeHeight
        )
    }
}
