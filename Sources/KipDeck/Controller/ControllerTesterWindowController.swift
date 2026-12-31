import AppKit
import KipControllerTesterCore
import KipControllerTesterUI
import StreamKit
import SwiftUI

/// Hosts one embedded KipControllerTester panel per connected controller.
/// Each window owns its `ControllerHubInputProvider`; closing the window stops and
/// releases that provider. Opening the same controller again brings its window forward.
@MainActor
final class ControllerTesterWindowController: NSObject, NSWindowDelegate {
    private struct Entry {
        let window: NSWindow
        let provider: ControllerHubInputProvider
        let controllerName: String
    }

    private weak var model: AppModel?
    private var entries: [ConnectedController.ID: Entry] = [:]

    private static let contentSize = NSSize(width: 960, height: 640)

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show(for controller: ConnectedController) {
        if let entry = entries[controller.id] {
            if entry.window.isMiniaturized {
                entry.window.deminiaturize(nil)
            }
            entry.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        guard let model else { return }
        KipControllerTesterCore.AppLanguage.setOverride(model.settings.language.testerLanguage)

        let provider = ControllerHubInputProvider(hub: model.controllerHub, controllerID: controller.id)
        let deviceID = ControllerHubInputProvider.deviceID(for: controller.id)
        let hostingView = NSHostingView(
            rootView: KipControllerTesterPanelView(provider: provider, deviceID: deviceID)
        )
        hostingView.autoresizingMask = [.width, .height]

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = windowTitle(for: controller.name, model: model)
        window.appearance = NSApp.appearance
        window.tabbingMode = .disallowed
        window.contentMinSize = Self.contentSize
        window.contentView = hostingView
        window.delegate = self
        window.center()

        entries[controller.id] = Entry(
            window: window,
            provider: provider,
            controllerName: controller.name
        )
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Keeps every open tester window's chrome language in sync with KipDeck's settings.
    func updateLanguage(_ language: AppLanguage) {
        KipControllerTesterCore.AppLanguage.setOverride(language.testerLanguage)
        guard let model else { return }
        for entry in entries.values {
            entry.window.title = windowTitle(for: entry.controllerName, model: model)
        }
    }

    private func windowTitle(for controllerName: String, model: AppModel) -> String {
        let l10n = AppLocalization(language: model.settings.language.resolved)
        return "\(l10n.t("手柄测试")) · \(controllerName)"
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = entries.first(where: { $0.value.window === window })?.key
        else { return }

        entries[id]?.provider.stop()
        entries[id] = nil
    }
}
