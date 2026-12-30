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
        layerContentsRedrawPolicy = .never
        attachVideoLayerIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()

        // A dedicated NSWindow may create this view before AppKit has made its
        // backing layer, so make sure the presenter layer is attached once the
        // view joins a window (otherwise decoded frames render to a black view).
        attachVideoLayerIfNeeded()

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

        attachVideoLayerIfNeeded()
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
        attachVideoLayerIfNeeded()
        updateDisplayRefreshRate()
        needsLayout = true
        layoutSubtreeIfNeeded()
        updateDrawableSize()
    }

    private func attachVideoLayerIfNeeded() {
        wantsLayer = true
        guard let hostLayer = layer else { return }
        hostLayer.backgroundColor = NSColor.black.cgColor
        let videoLayer = renderer.systemVideoPresenter.layer
        if videoLayer.superlayer !== hostLayer {
            videoLayer.removeFromSuperlayer()
            hostLayer.addSublayer(videoLayer)
        }
        videoLayer.frame = bounds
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