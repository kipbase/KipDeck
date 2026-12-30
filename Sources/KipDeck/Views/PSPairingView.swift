import PSKit
import SwiftUI

struct PSPairingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.localization) private var l10n

    @State private var host = ""
    @State private var pin = ""
    @State private var isRegistering = false
    @State private var isRemoteRegistering = false
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case host
        case pin
    }

    private struct Candidate: Identifiable, Hashable {
        let id: String
        let name: String
        let detail: String
        let hostAddress: String?
        let remoteDevice: PSNRemoteDevice?
    }

    private var accountName: String {
        let onlineID = model.pendingPSAccount?.onlineID?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (onlineID?.isEmpty == false ? onlineID : nil) ?? l10n.t("PSN 账号")
    }

    private var candidates: [Candidate] {
        var results: [Candidate] = []
        var indexByName: [String: Int] = [:]

        for device in model.pendingPSRemoteDevices {
            let key = device.name.lowercased()
            guard indexByName[key] == nil else { continue }
            indexByName[key] = results.count
            results.append(
                Candidate(
                    id: "psn-\(device.duid)",
                    name: device.name,
                    detail: l10n.t("PSN 账号"),
                    hostAddress: nil,
                    remoteDevice: device
                )
            )
        }

        for console in model.pendingPSDiscoveredConsoles {
            let key = console.name.lowercased()
            if let index = indexByName[key] {
                results[index] = Candidate(
                    id: results[index].id,
                    name: results[index].name,
                    detail: l10n.t("PSN 账号 · 局域网"),
                    hostAddress: console.hostAddress,
                    remoteDevice: results[index].remoteDevice
                )
            } else {
                indexByName[key] = results.count
                results.append(
                    Candidate(
                        id: "lan-\(console.hostAddress)-\(console.name)",
                        name: console.name,
                        detail: l10n.f("局域网 · %@", console.hostAddress),
                        hostAddress: console.hostAddress,
                        remoteDevice: nil
                    )
                )
            }
        }
        return results
    }

    private var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isBusy: Bool {
        isRegistering || isRemoteRegistering
    }

    private var canSubmit: Bool {
        !isBusy
            && !trimmedHost.isEmpty
            && pin.count == 8
            && pin.allSatisfy(\.isNumber)
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color.appLoginGradientTop, Color.appLoginGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    if model.isScanningPendingPS {
                        HStack(spacing: 9) {
                            ProgressView()
                                .controlSize(.small)
                            Text(l10n.t("正在查找账号下和局域网中的 PS5 主机…"))
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                    } else if !candidates.isEmpty {
                        candidateList
                    } else {
                        Text(l10n.t("没有自动发现到主机。请确认 PS5 已开启远程游玩，并在下方手动输入主机 IP 和 8 位配对码。"))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    formCard

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.appErrorText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(.white)
                            }
                            Text(isRemoteRegistering ? l10n.t("正在远程注册…") : (isRegistering ? l10n.t("正在配对…") : l10n.t("配对并进入")))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.appPlayStationBlueBright, Color.appPlayStationBlue],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                        .opacity(canSubmit ? 1 : 0.45)
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .padding(.top, 2)
                }
                .padding(.horizontal, 28)
                .padding(.top, 28)
                .padding(.bottom, 32)
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
            }

            VStack {
                HStack {
                    backButton
                    Spacer()
                }
                Spacer()
            }
            .padding(.leading, 24)
            .padding(.top, 18)
        }
        .task {
            await model.scanPendingPlayStationCandidates()
        }
        .onAppear {
            focusedField = trimmedHost.isEmpty ? .host : .pin
        }
        .onChange(of: model.pendingPSDiscoveredConsoles) { _, discovered in
            guard trimmedHost.isEmpty, let firstWithHost = discovered.first(where: { !$0.hostAddress.isEmpty }) else {
                return
            }
            host = firstWithHost.hostAddress
            focusedField = .pin
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.appLogoTileTop, Color.appLogoTileBottom],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                Image(systemName: "playstation.logo")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 36, height: 36)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.appPlayStationBlueBright, Color.appPlayStationBlue],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .frame(width: 68, height: 68)
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.appLogoStroke, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(l10n.t("配对 PlayStation 主机"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.appTextPrimary)
                Text(l10n.f("已登录 %@，需要先配对至少一台主机才能进入主界面。", accountName))
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.appTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 12)
    }

    private var candidateList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t("找到的主机"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.appTextSecondary)
                .padding(.horizontal, 4)

            Text(l10n.t("PSN 账号下的主机可直接远程注册，无需 8 位配对码；也可以填入局域网 IP 使用本地配对。"))
                .font(.system(size: 11))
                .foregroundStyle(Color.appTextTertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                    HStack(spacing: 12) {
                        Image(systemName: "playstation.logo")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.appPlayStationBlueBright)
                            .frame(width: 26)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(candidate.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.appTextPrimary)
                            Text(candidate.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.appTextSecondary)
                        }
                        Spacer(minLength: 12)
                        if let device = candidate.remoteDevice {
                            Button {
                                submitRemote(device: device, hostAddress: candidate.hostAddress)
                            } label: {
                                HStack(spacing: 5) {
                                    if isRemoteRegistering {
                                        ProgressView()
                                            .controlSize(.mini)
                                    }
                                    Text(l10n.t("远程注册"))
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .disabled(isBusy)
                        }
                        if let address = candidate.hostAddress {
                            Button(l10n.t("填入 IP")) {
                                host = address
                                focusedField = .pin
                            }
                            .buttonStyle(.glass)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .disabled(isBusy)
                        } else if candidate.remoteDevice == nil {
                            Text(l10n.t("需填写 IP"))
                                .font(.system(size: 11))
                                .foregroundStyle(Color.appTextTertiary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)

                    if index < candidates.count - 1 {
                        SettingsDivider()
                    }
                }
            }
            .cardBackground(cornerRadius: 14)
        }
    }

    private var formCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                Text(l10n.t("主机 IP 地址"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                TextField(l10n.t("例如 192.168.1.50"), text: $host)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color.appTextPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.appFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.appStroke, lineWidth: 1)
                    )
                    .focused($focusedField, equals: .host)
                    .disabled(isBusy)
                    .onSubmit {
                        focusedField = .pin
                    }
            }

            VStack(alignment: .leading, spacing: 7) {
                Text(l10n.t("8 位配对码"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appTextPrimary)
                TextField(l10n.t("8 位数字"), text: $pin)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Color.appTextPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.appFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.appStroke, lineWidth: 1)
                    )
                    .focused($focusedField, equals: .pin)
                    .disabled(isBusy)
                    .onSubmit {
                        submitIfPossible()
                    }
                    .onChange(of: pin) { _, newValue in
                        let digits = String(newValue.filter(\.isNumber).prefix(8))
                        if digits != newValue {
                            pin = digits
                        }
                    }
            }

            VStack(alignment: .leading, spacing: 7) {
                Label(
                    l10n.t("在 PS5 上打开：设置 → 系统 → 远程游玩 → 配对设备，保持该页面开启，然后输入屏幕上显示的 8 位数字。"),
                    systemImage: "playstation.logo"
                )
                Text(l10n.t("如果 PS5 和电脑不在同一网段，请填写 PS5 的局域网 IP 地址，并确保电脑可以访问该地址。"))
                Text(l10n.t("目前仅支持配对 PS5；不支持 PS4 / PS4 Pro。"))
                    .foregroundStyle(Color.appTextSecondary)
            }
            .font(.system(size: 11.5))
            .foregroundStyle(Color.appTextTertiary)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .cardBackground(cornerRadius: 16)
    }

    private var backButton: some View {
        Button {
            model.cancelPendingPlayStationPairing()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                Text(model.canReturnToMainFromLogin ? l10n.t("返回主界面") : l10n.t("取消"))
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Color.appTextPrimary)
            .padding(.horizontal, 13)
            .frame(height: 32)
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }

    private func submitRemote(device: PSNRemoteDevice, hostAddress: String?) {
        guard !isBusy else { return }
        errorMessage = nil
        isRemoteRegistering = true

        Task { @MainActor in
            do {
                _ = try await model.registerPendingPlayStationConsole(
                    remoteDevice: device,
                    hostAddress: hostAddress
                )
            } catch {
                errorMessage = AppModel.message(for: error, localization: l10n)
                isRemoteRegistering = false
            }
        }
    }

    private func submitIfPossible() {
        guard canSubmit else { return }
        submit()
    }

    private func submit() {
        guard canSubmit else { return }
        focusedField = nil
        errorMessage = nil
        isRegistering = true
        let host = trimmedHost
        let pin = pin

        Task { @MainActor in
            do {
                _ = try await model.registerPendingPlayStationConsole(host: host, pin: pin)
            } catch {
                errorMessage = AppModel.message(for: error, localization: l10n)
                isRegistering = false
            }
        }
    }
}