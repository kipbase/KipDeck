#if DEBUG
import SwiftUI
import XboxKit

extension AppModel {
    /// Mock model used only by Xcode Previews. No network or Keychain access happens.
    @MainActor
    static func preview() -> AppModel {
        let model = AppModel()
        model.gamertag = "kipbase"
        model.consoles = [
            Console(
                id: "F4000F6953A445A5",
                name: "客厅主机",
                consoleType: "XboxSeriesX",
                powerState: .connectedStandby
            ),
            Console(
                id: "FD000A1B2C3D4E5F",
                name: "书房主机",
                consoleType: "XboxSeriesS",
                powerState: .on
            ),
        ]
        model.hasLoadedConsolesOnce = true
        model.route = .signedIn
        return model
    }

    @MainActor
    static func previewWaitingForCode() -> AppModel {
        let model = AppModel.preview()
        model.route = .signedOut
        model.signInPhase = .waiting(
            DeviceCodePrompt(
                userCode: "K7Q2PX4M",
                verificationURL: URL(string: "https://www.microsoft.com/link")!,
                verificationURLComplete: URL(string: "https://www.microsoft.com/link")!,
                expiresAt: .distantFuture,
                deviceCode: "preview",
                pollInterval: .seconds(5)
            )
        )
        return model
    }
}

#Preview("登录页") {
    LoginView()
        .environment(AppModel.preview())
        .frame(width: 1120, height: 720)
        .preferredColorScheme(.dark)
}

#Preview("登录页 · 输入代码") {
    LoginView()
        .environment(AppModel.previewWaitingForCode())
        .frame(width: 1120, height: 720)
        .preferredColorScheme(.dark)
}

#Preview("主机列表") {
    MainView()
        .environment(AppModel.preview())
        .frame(width: 1120, height: 720)
        .preferredColorScheme(.dark)
}

#Preview("主机卡片") {
    ZStack {
        Color.appBackground
        HStack(spacing: 20) {
            ConsoleCard(
                console: Console(
                    id: "F4000F6953A445A5",
                    name: "客厅主机",
                    consoleType: "XboxSeriesX",
                    powerState: .connectedStandby
                )
            )
            ConsoleCard(
                console: Console(
                    id: "FD000A1B2C3D4E5F",
                    name: "书房主机",
                    consoleType: "XboxSeriesS",
                    powerState: .on
                )
            )
        }
        .padding(30)
        .frame(width: 800)
    }
    .environment(AppModel.preview())
    .preferredColorScheme(.dark)
}

#Preview("设置 · 通用") {
    SettingsView(tab: .general)
        .environment(AppModel.preview())
        .frame(width: 894, height: 720)
        .preferredColorScheme(.dark)
}

#Preview("设置 · 手柄") {
    SettingsView(tab: .controller)
        .environment(AppModel.preview())
        .frame(width: 894, height: 720)
        .preferredColorScheme(.dark)
}

#Preview("设置 · 关于") {
    SettingsView(tab: .about)
        .environment(AppModel.preview())
        .frame(width: 894, height: 720)
        .preferredColorScheme(.dark)
}
#endif