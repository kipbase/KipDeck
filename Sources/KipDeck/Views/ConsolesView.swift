import SwiftUI
import XboxKit

struct ConsolesView: View {
    @Environment(AppModel.self) private var model

    private let columns = [
        GridItem(
            .adaptive(minimum: ConsoleCard.width, maximum: ConsoleCard.width),
            spacing: 16,
            alignment: .top
        )
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("主机")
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
                .help("刷新主机列表")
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

                    if model.consoles.isEmpty && !model.hasLoadedConsolesOnce {
                        HStack(spacing: 10) {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在读取主机列表…")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 220)
                    } else if model.consoles.isEmpty {
                        if model.consolesError == nil {
                            EmptyConsolesView {
                                Task { await model.refreshConsoles() }
                            }
                        }
                    } else {
                        GlassEffectContainer(spacing: 16) {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                                ForEach(model.consoles) { console in
                                    ConsoleCard(console: console)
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
    let console: Console

    private var isWaking: Bool {
        model.wakingConsoleIDs.contains(console.id)
    }

    private var isStarting: Bool {
        model.startingConsoleID == console.id
    }

    private var isOtherStarting: Bool {
        model.startingConsoleID != nil && !isStarting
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
                model.startStream(console)
            } label: {
                HStack(spacing: 8) {
                    if isStarting {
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
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .tint(Color.appGreenDeep)
            .disabled(isStarting || model.startingConsoleID != nil)
            .opacity(isOtherStarting ? 0.5 : 1)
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
        guard isStarting else { return "开始串流" }
        return console.powerState == .on ? "正在连接…" : "正在唤醒并连接…"
    }

    private var wakeButtonTitle: String {
        if isWaking { return "唤醒中…" }
        return console.powerState == .on ? "已开机" : "远程唤醒"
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

    private var text: String {
        switch state {
        case .on: "在线"
        case .connectedStandby: "待机"
        case .off: "离线"
        case .unknown: "未知"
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

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color(red: 0.95, green: 0.62, blue: 0.4))
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextPrimary)
                .textSelection(.enabled)
            Spacer()
            Button("重试", action: retry)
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
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Color.appTextTertiary)
            Text("没有找到 XBOX 主机")
                .font(.system(size: 17, weight: .semibold))
            Text("请确认已在这台 XBOX 上开启「远程功能」，并用同一 Microsoft 账号登录。")
                .font(.system(size: 13))
                .foregroundStyle(Color.appTextSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button("重新扫描", action: retry)
                .buttonStyle(.plain)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(Capsule().fill(Color.appGreen.opacity(0.9)))
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}