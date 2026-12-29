import AppKit
import QuartzCore
import StreamKit
import SwiftUI

struct StreamVideoView: NSViewRepresentable {
    let renderer: StreamRenderer

    func makeNSView(context: Context) -> StreamVideoHostView {
        StreamVideoHostView(renderer: renderer)
    }

    func updateNSView(_ nsView: StreamVideoHostView, context: Context) {}
}

final class StreamVideoHostView: NSView {
    private let renderer: StreamRenderer
    private var refreshLink: CADisplayLink?

    init(renderer: StreamRenderer) {
        self.renderer = renderer
        super.init(frame: .zero)

        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(renderer.systemVideoPresenter.layer)
        layerContentsRedrawPolicy = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        refreshLink?.invalidate()
        refreshLink = nil

        let notifications = NotificationCenter.default
        notifications.removeObserver(
            self,
            name: NSWindow.didChangeScreenNotification,
            object: nil
        )
        notifications.removeObserver(
            self,
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        updateDisplayRefreshRate()

        guard let window, self.window != nil else { return }

        let link = displayLink(target: self, selector: #selector(compositeFrame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        refreshLink = link

        notifications.addObserver(
            self,
            selector: #selector(screenChanged(_:)),
            name: NSWindow.didChangeScreenNotification,
            object: window
        )
        notifications.addObserver(
            self,
            selector: #selector(screenChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        updateDrawableSize()
    }

    override func layout() {
        super.layout()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.systemVideoPresenter.layer.frame = bounds
        CATransaction.commit()

        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    func reattachVideo() {
        layer?.addSublayer(renderer.systemVideoPresenter.layer)
        updateDisplayRefreshRate()
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateDrawableSize()
    }

    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 2
        renderer.setDrawableSize(CGSize(width: bounds.width * scale, height: bounds.height * scale))
    }

    private func updateDisplayRefreshRate() {
        let refreshRate = window?.screen?.maximumFramesPerSecond ?? 0
        let showsVideo = renderer.systemVideoPresenter.layer.superlayer === layer
        let minimumHighRefreshRate = 119
        renderer.setDisplaySupportsHighRefresh(showsVideo && refreshRate >= minimumHighRefreshRate)
    }

    @objc private func screenChanged(_ notification: Notification) {
        updateDisplayRefreshRate()
        updateDrawableSize()
    }

    @objc private func compositeFrame(_ link: CADisplayLink) {}
}