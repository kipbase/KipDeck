import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model,
            let session = model.streamSession,
            model.settings.disconnectOnQuit,
            !session.isStoppingOrEnded
        else {
            return .terminateNow
        }

        Task { @MainActor in
            await session.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }

        return .terminateLater
    }
}