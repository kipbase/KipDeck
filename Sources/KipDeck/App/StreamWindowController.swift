import AppKit
import SwiftUI

/// Owns the single dedicated stream window. The main window stays on the console
/// list, and this window hosts the active Xbox or PlayStation stream at 16:9.
@MainActor
final class StreamWindowController: NSObject, NSWindowDelegate {
    private weak var model: AppModel?
    private var window: NSWindow?
    private var isClosingProgrammatically = false

    private static let aspectRatio: CGFloat = 16.0 / 9.0
    private static let defaultContentSize = NSSize(width: 1152, height: 648)
    private static let minimumContentSize = NSSize(width: 960, height: 540)

    init(model: AppModel, title: String) {
        self.model = model
        super.init()

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = title
        window.appearance = NSApp.appearance
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        window.contentMinSize = Self.minimumContentSize
        window.contentMaxSize = NSSize(width: 16000, height: 16000)
        window.delegate = self

        let hostingView = NSHostingView(rootView: StreamWindowView().environment(model))
        hostingView.wantsLayer = true
        hostingView.autoresizingMask = [.width, .height]
        window.contentView = hostingView
        window.setContentSize(Self.defaultContentSize)
        center(window)

        self.window = window
    }

    func updateTitle(_ title: String) {
        window?.title = title
    }

    func show() {
        guard let window else { return }
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
    }

    /// Programmatic close used when the stream ends or the app leaves the stream.
    /// Does not invoke `windowShouldClose`, so it never tears the session down twice.
    func close() {
        isClosingProgrammatically = true
        guard let window = detachWindow() else { return }
        window.close()
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if !isClosingProgrammatically {
            model?.disconnectActiveStreamFromWindow()
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosingProgrammatically else { return }
        _ = detachWindow()
        model?.streamWindowDidClose(self)
    }

    private func detachWindow() -> NSWindow? {
        guard let window else { return nil }
        self.window = nil
        window.delegate = nil
        return window
    }

    // MARK: - Aspect ratio

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let aspectRatio = Self.aspectRatio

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
        // height when the user is dragging a purely vertical edge.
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

    private func center(_ window: NSWindow) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1",
           let screen = NSScreen.screens.first {
            let visible = screen.visibleFrame
            window.setFrameOrigin(NSPoint(
                x: visible.midX - window.frame.width / 2,
                y: visible.midY - window.frame.height / 2
            ))
            return
        }
        #endif
        window.center()
    }
}