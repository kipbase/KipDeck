import PSKit
import SwiftUI
import XboxKit

struct ConsolesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    private let columns = [
        GridItem(
            .adaptive(minimum: ConsoleCard.width, maximum: ConsoleCard.width),
            spacing: 16,
            alignment: .top
        )
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(l10n.t("主机"))
                    .font(.system(size: 28, weight: .bold))
                Spacer()
                Button {
                    Task { await model.refreshConsoles() }
                } label: {
                    ZStack {
                        if model.isLoadingConsoles {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.appTextPrimary)
                        }
                    }
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.isLoadingConsoles)
                .help(l10n.t("刷新主机列表"))
            }
            .padding(.horizontal, 34)
            .padding(.top, 30)
            .padding(.bottom, 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let error = model.consolesError {
                        ErrorBanner(message: error) {
                            Task { await model.refreshConsoles() }
                        }
                    }

                    if let error = model.psConsolesError {
                        ErrorBanner(message: error) {
                            Task { await model.refreshConsoles() }
                        }
                    }

                    let hasAnyConsole = !model.consoles.isEmpty || !model.psConsoles.isEmpty

                    if !hasAnyConsole && !model.hasLoadedConsolesOnce {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text(l10n.t("正在扫描主机…"))
                                .font(.system(size: 13))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else if !hasAnyConsole {
                        if model.consolesError == nil && model.psConsolesError == nil {
                            EmptyConsolesView {
                                model.beginAddingAccount()
                            }
                        }
                    } else {
                        GlassEffectContainer(spacing: 16) {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                                ForEach(model.consoles) { console in
                                    ConsoleCard(console: console)
                                }
                                ForEach(model.psConsoles) { console in
                                    PSConsoleCard(console: console)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 34)
                .padding(.top, 10)
                .padding(.bottom, 32)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct ConsoleCard: View {
    static let width: CGFloat = 300
    static let height: CGFloat = 384

    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    let console: Console

    private var isWaking: Bool {
        model.wakingConsoleIDs.contains(console.id)
    }

    private var isStarting: Bool {
        model.startingConsoleID == console.id
    }

    private var isCoolingDown: Bool {
        model.isXboxConsoleCoolingDown(console.id)
    }

    private var isStreaming: Bool {
        model.isXboxConsoleStreaming(console.id)
    }

    private var isOtherStreamActive: Bool {
        model.hasActiveStream && !isStreaming
    }

    private var isOtherStarting: Bool {
        model.startingConsoleID != nil && !isStarting
    }

    private var isBlockedByOtherConsole: Bool {
        isOtherStreamActive || isOtherStarting
    }

    var body: some View {
        VStack(spacing: 0) {
            ConsoleDeviceArt(consoleType: console.consoleType)
                .frame(height: 172)
                .frame(maxWidth: .infinity)

            Text(console.modelName)
                .font(.system(size: 17, weight: .bold))
                .padding(.top, 4)

            Text("\(console.name) · \(console.id)")
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 4)

            PowerTag(state: console.powerState)
                .padding(.top, 9)

            Button {
                if isStreaming {
                    model.focusStreamWindow()
                } else {
                    model.startStream(console)
                }
            } label: {
                HStack(spacing: 8) {
                    if isStarting || isCoolingDown {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text(buttonTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
            }
            .buttonStyle(ProminentGreenButtonStyle())
            .disabled(isCoolingDown || isStarting || isOtherStarting || isOtherStreamActive)
            .opacity(isCoolingDown ? 0.72 : (isBlockedByOtherConsole ? 0.5 : 1))
            .padding(.top, 16)

            Button {
                model.wake(console)
            } label: {
                HStack(spacing: 8) {
                    if isWaking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(wakeButtonTitle)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Color.appTextPrimary.opacity(console.powerState == .on ? 0.4 : 0.88))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .disabled(isWaking || console.powerState == .on)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(width: Self.width, height: Self.height, alignment: .top)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var buttonTitle: String {
        if isStreaming { return l10n.t("回到串流窗口") }
        if isCoolingDown { return l10n.t("正在结束会话…") }
        guard isStarting else { return l10n.t("开始串流") }
        return console.powerState == .on ? l10n.t("正在连接…") : l10n.t("正在唤醒并连接…")
    }

    private var wakeButtonTitle: String {
        if isWaking { return l10n.t("唤醒中…") }
        return l10n.t("唤醒主机")
    }
}

struct PSConsoleCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    @State private var isEditing = false
    let console: PSConsole

    private var isWaking: Bool {
        model.wakingPlayStationConsoleIDs.contains(console.id)
    }

    private var isCoolingDown: Bool {
        model.isPlayStationConsoleCoolingDown(console.id)
    }

    private var isStreaming: Bool {
        model.isPlayStationConsoleStreaming(console.id)
    }

    private var isOtherStreamActive: Bool {
        model.hasActiveStream && !isStreaming
    }

    private var isOtherStarting: Bool {
        model.startingConsoleID != nil && model.startingConsoleID != console.id
    }

    private var isBlockedByOtherConsole: Bool {
        isOtherStreamActive || isOtherStarting
    }

    private var buttonTitle: String {
        if isStreaming { return l10n.t("回到串流窗口") }
        if isCoolingDown { return l10n.t("正在结束会话…") }
        return model.startingConsoleID == console.id ? l10n.t("正在唤醒…") : l10n.t("开始串流")
    }

    private var wakeButtonTitle: String {
        if isWaking { return l10n.t("唤醒中…") }
        return l10n.t("唤醒主机")
    }

    private var modelName: String {
        switch console.model {
        case .playStation5: "PlayStation 5"
        case .playStation4: "PlayStation 4"
        case .playStation4Pro: "PlayStation 4 Pro"
        }
    }

    private var subtitle: String {
        if let address = console.hostAddress, !address.isEmpty {
            return "\(console.name) · \(address)"
        }
        if let mac = console.macAddress, !mac.isEmpty {
            return "\(console.name) · \(mac)"
        }
        return console.name
    }

    private var statusText: String {
        console.isRegistered ? l10n.t("已绑定") : l10n.t("未配对")
    }

    var body: some View {
        VStack(spacing: 0) {
            ConsoleDeviceArt(consoleType: console.model == .playStation5 ? "PlayStation5" : "PlayStation4")
                .frame(height: 172)
                .frame(maxWidth: .infinity)

            Text(modelName)
                .font(.system(size: 17, weight: .bold))
                .padding(.top, 4)

            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 4)

            Text(statusText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(
                        console.isRegistered
                            ? Color.appPlayStationBlue
                            : Color.appPlayStationBlueBright.opacity(0.85)
                    )
                )
                .padding(.top, 9)

            Button {
                if isStreaming {
                    model.focusStreamWindow()
                } else {
                    model.startPlayStationStream(console)
                }
            } label: {
                HStack(spacing: 7) {
                    if model.startingConsoleID == console.id || isCoolingDown {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(buttonTitle)
                }
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.appPlayStationBlueBright, Color.appPlayStationBlue],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
            }
            .buttonStyle(.plain)
            .disabled(isCoolingDown || model.startingConsoleID != nil || isOtherStreamActive)
            .opacity(isCoolingDown ? 0.72 : (isBlockedByOtherConsole ? 0.5 : 1))
            .padding(.top, 16)

            Button {
                Task { await model.wakePlayStation(console) }
            } label: {
                HStack(spacing: 8) {
                    if isWaking {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(wakeButtonTitle)
                        .font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(Color.appTextPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .disabled(isWaking)
            .padding(.top, 8)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 24)
        .frame(width: ConsoleCard.width, height: ConsoleCard.height, alignment: .top)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button {
                isEditing = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                    .frame(width: 30, height: 30)
                    .contentShape(Circle())
                    .glassEffect(.regular.interactive(), in: Circle())
                    .overlay {
                        Circle()
                            .strokeBorder(Color.appLogoStroke, lineWidth: 1)
                    }
                    .shadow(color: Color.appShadow.opacity(0.25), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .help(l10n.t("编辑主机"))
            .padding(12)
        }
        .popover(isPresented: $isEditing, arrowEdge: .bottom) {
            PSEditConsolePopover(console: console)
                .environment(model)
        }
    }
}

private struct PSEditConsolePopover: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n
    @Environment(\.dismiss) private var dismiss
    let console: PSConsole
    @State private var name: String
    @State private var host: String
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(console: PSConsole) {
        self.console = console
        _name = State(initialValue: console.name)
        _host = State(initialValue: console.hostAddress ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(l10n.t("编辑主机"))
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("主机名称"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.appTextSecondary)
                TextField(l10n.t("主机名称"), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await save() }
                    }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t("IP 地址"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.appTextSecondary)
                TextField("192.168.1.50", text: $host)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        Task { await save() }
                    }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Text(l10n.t("取消"))
                        .frame(minWidth: 54)
                }
                .buttonStyle(.glass)
                .keyboardShortcut(.cancelAction)

                Button {
                    Task { await save() }
                } label: {
                    HStack(spacing: 6) {
                        if isSaving {
                            ProgressView()
                                .controlSize(.small)
                        }
                        Text(l10n.t("保存"))
                    }
                    .frame(minWidth: 64)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.appPlayStationBlue)
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func save() async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }

        if let error = await model.updatePlayStationConsole(id: console.id, name: name, host: host) {
            errorMessage = error
        } else {
            dismiss()
        }
    }
}

struct ConsoleDeviceArt: View {
    let consoleType: String

    var body: some View {
        ZStack {
            RadialGradient(
                colors: [Color.appArtGlow, .clear],
                center: .center,
                startRadius: 10,
                endRadius: 120
            )

            switch consoleType {
            case "XboxSeriesX":
                consoleImage("ConsoleXSX")
            case "XboxSeriesS":
                consoleImage("ConsoleXSS")
            case "XboxOneX":
                consoleImage("ConsoleOneX")
            case "XboxOneS":
                consoleImage("ConsoleOneS")
            case "XboxOne":
                consoleImage("ConsoleOne")
            case "PlayStation5":
                consoleImage("ConsolePS5")
            case "PlayStation4":
                consoleImage("ConsolePS4")
            default:
                oneBody
            }
        }
    }

    private func consoleImage(_ name: String) -> some View {
        Image(name)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .padding(.horizontal, 8)
    }

    private var oneBody: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.appArtBodyTop, Color.appArtBodyBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 138, height: 92)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.appStroke, lineWidth: 1)
                )
                .shadow(color: Color.appShadow, radius: 16, y: 10)

            Circle()
                .fill(Color.white)
                .frame(width: 4, height: 4)
                .padding(.leading, 14)
                .padding(.top, 14)
        }
    }
}

struct PowerTag: View {
    let state: Console.PowerState
    @Environment(\.localization) private var l10n

    private var text: String {
        switch state {
        case .on: l10n.t("在线")
        case .connectedStandby: l10n.t("待机")
        case .off: l10n.t("离线")
        case .unknown: l10n.t("未知")
        }
    }

    private var color: Color {
        switch state {
        case .on: Color.appGreenDeep
        case .connectedStandby: Color.appOrange
        case .off, .unknown: Color.appOffTag
        }
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .padding(.vertical, 4)
            .background(Capsule().fill(color))
    }
}

struct ErrorBanner: View {
    let message: String
    let retry: () -> Void
    @Environment(\.localization) private var l10n

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(red: 0.95, green: 0.62, blue: 0.4))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextPrimary)
                .textSelection(.enabled)
            Spacer()
            Button(l10n.t("重试"), action: retry)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appAccentText)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .cardBackground(cornerRadius: 12)
    }
}

struct EmptyConsolesView: View {
    let onAddAccount: () -> Void
    @Environment(\.localization) private var l10n

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.appTextTertiary)
            Text(l10n.t("没有找到主机"))
                .font(.system(size: 17, weight: .semibold))
            Text(l10n.t("请确认主机已开启远程功能，并用同一账号登录。"))
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 400)
            Button(l10n.t("添加账号"), action: onAddAccount)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.appBackground)
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [
                                Color.appTextPrimary.opacity(0.86),
                                Color.appTextPrimary
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                )
                .overlay(
                    Capsule().strokeBorder(Color.appStroke, lineWidth: 1)
                )
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}