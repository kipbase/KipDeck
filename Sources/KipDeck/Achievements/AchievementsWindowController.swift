import AppKit
import SwiftUI

/// Hosts one achievements window per account, opened from the sidebar avatar.
/// Closing the window releases it; opening the same account again brings its
/// window forward.
///
/// Design prototype: the window currently renders mock data until the
/// standalone achievements package is wired in.
@MainActor
final class AchievementsWindowController: NSObject, NSWindowDelegate {
    private struct Entry {
        let window: NSWindow
        let account: LinkedAccount
    }

    private weak var model: AppModel?
    private var entries: [String: Entry] = [:]

    private static let defaultContentSize = NSSize(width: 1060, height: 700)
    private static let minimumContentSize = NSSize(width: 920, height: 600)

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func show(for account: LinkedAccount) {
        if let entry = entries[account.id] {
            if entry.window.isMiniaturized {
                entry.window.deminiaturize(nil)
            }
            entry.window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        guard let model else { return }
        let localization = AppLocalization(language: model.settings.language.resolved)
        let window = makeWindow(for: account, localization: localization)
        entries[account.id] = Entry(window: window, account: account)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateLanguage(_ language: AppLanguage) {
        guard let model else { return }
        let localization = AppLocalization(language: language.resolved)
        for entry in entries.values {
            entry.window.title = windowTitle(for: entry.account, localization: localization)
            entry.window.contentView = makeHostingView(for: entry.account, localization: localization)
        }
    }

    private func makeWindow(for account: LinkedAccount, localization: AppLocalization) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultContentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = windowTitle(for: account, localization: localization)
        window.appearance = NSApp.appearance
        window.tabbingMode = .disallowed
        window.contentMinSize = Self.minimumContentSize
        window.contentView = makeHostingView(for: account, localization: localization)
        window.delegate = self
        window.center()
        return window
    }

    private func makeHostingView(
        for account: LinkedAccount,
        localization: AppLocalization
    ) -> NSHostingView<some View> {
        let rootView = AchievementsView(
            accountName: account.displayName,
            accountAvatarURL: account.avatarURL,
            accountGamerscore: AchievementPrototypeData.accountGamerscore,
            games: AchievementPrototypeData.games
        )
        .environment(\.localization, localization)
        .environment(\.locale, localization.locale)

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.autoresizingMask = [.width, .height]
        return hostingView
    }

    private func windowTitle(for account: LinkedAccount, localization: AppLocalization) -> String {
        "\(localization.t("游戏成就")) · \(account.displayName)"
    }

    // MARK: - NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let key = entries.first(where: { $0.value.window === window })?.key
        else { return }
        entries[key] = nil
    }
}
