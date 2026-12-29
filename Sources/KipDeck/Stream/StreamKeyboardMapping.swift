import AppKit
import StreamKit
import SwiftUI

/// Installs a local keyboard monitor for the stream window and forwards mapped
/// keys to StreamKit's virtual gamepad.
@MainActor
final class StreamKeyboardMonitor {
    private let controllerHub: ControllerHub
    private var keyboardGamepad: KeyboardGamepad
    private var isEnabled: Bool
    private var eventMonitor: Any?
    private weak var view: NSView?

    init(controllerHub: ControllerHub, bindings: [KeyboardKeyBinding], isEnabled: Bool) {
        self.controllerHub = controllerHub
        self.keyboardGamepad = KeyboardGamepad(bindings: bindings.streamKitBindings)
        self.isEnabled = isEnabled
    }

    func configure(bindings: [KeyboardKeyBinding], isEnabled: Bool) {
        let updated = KeyboardGamepad(bindings: bindings.streamKitBindings)
        if updated != keyboardGamepad {
            keyboardGamepad.releaseAll()
            controllerHub.gamepadRouter.setKeyboard(keyboardGamepad.state)
            keyboardGamepad = updated
        }
        self.isEnabled = isEnabled
        if !isEnabled {
            releaseAll()
        }
    }

    func install(for view: NSView) {
        if eventMonitor != nil, self.view === view {
            return
        }
        uninstall()
        self.view = view

        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .keyUp, .flagsChanged]
        ) { [weak self] event in
            let keyCode = event.keyCode
            let type = event.type
            let modifiers = event.modifierFlags
            let windowNumber = event.windowNumber

            let isConsumed = MainActor.assumeIsolated {
                self?.consume(
                    keyCode: keyCode,
                    type: type,
                    modifiers: modifiers,
                    windowNumber: windowNumber
                ) ?? false
            }
            return isConsumed ? nil : event
        }
    }

    func uninstall() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        eventMonitor = nil
        if view != nil {
            releaseAll()
        }
        view = nil
    }

    private func consume(
        keyCode: UInt16,
        type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags,
        windowNumber: Int
    ) -> Bool {
        guard let window = view?.window, window.windowNumber == windowNumber else {
            return false
        }
        guard !modifiers.contains(.command) else { return false }
        guard isEnabled else { return false }

        switch type {
        case .keyDown:
            return handle(keyCode, isDown: true)
        case .keyUp:
            return handle(keyCode, isDown: false)
        case .flagsChanged:
            guard let flag = KeyboardKeyNames.modifierFlag(for: keyCode) else {
                return false
            }
            _ = handle(keyCode, isDown: modifiers.contains(flag))
            return false
        default:
            return false
        }
    }

    private func handle(_ keyCode: UInt16, isDown: Bool) -> Bool {
        let handled = keyboardGamepad.setKey(keyCode, isDown: isDown)
        if handled {
            controllerHub.gamepadRouter.setKeyboard(keyboardGamepad.state)
        }
        return handled
    }

    private func releaseAll() {
        keyboardGamepad.releaseAll()
        controllerHub.gamepadRouter.setKeyboard(keyboardGamepad.state)
    }
}

/// Invisible host view that keeps the keyboard monitor attached to the stream window.
struct StreamKeyboardCaptureView: NSViewRepresentable {
    let controllerHub: ControllerHub
    let bindings: [KeyboardKeyBinding]
    let isEnabled: Bool

    func makeCoordinator() -> StreamKeyboardMonitor {
        StreamKeyboardMonitor(
            controllerHub: controllerHub,
            bindings: bindings,
            isEnabled: isEnabled
        )
    }

    func makeNSView(context: Context) -> KeyboardCaptureHostView {
        let host = KeyboardCaptureHostView()
        let monitor = context.coordinator
        host.didMoveToWindowHandler = { [weak host] window in
            guard let host else { return }
            if window != nil {
                monitor.install(for: host)
            } else {
                monitor.uninstall()
            }
        }
        if host.window != nil {
            monitor.install(for: host)
        }
        return host
    }

    func updateNSView(_ nsView: KeyboardCaptureHostView, context: Context) {
        context.coordinator.configure(bindings: bindings, isEnabled: isEnabled)
        if nsView.window != nil {
            context.coordinator.install(for: nsView)
        }
    }

    static func dismantleNSView(
        _ nsView: KeyboardCaptureHostView,
        coordinator: StreamKeyboardMonitor
    ) {
        coordinator.uninstall()
    }
}

final class KeyboardCaptureHostView: NSView {
    var didMoveToWindowHandler: (@MainActor (NSWindow?) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        didMoveToWindowHandler?(window)
    }
}