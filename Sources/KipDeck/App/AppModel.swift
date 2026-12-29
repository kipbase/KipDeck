import AppKit
import Foundation
import Observation
import StreamKit
import XboxKit

@MainActor
@Observable
final class AppModel {
    enum Route {
        case loading
        case signedOut
        case signedIn
    }

    enum SignInPhase: Equatable {
        case idle
        case starting
        case waiting(DeviceCodePrompt)
        case failed(String)
    }

    let settings: SettingsStore
    let controllerHub: ControllerHub

    private let runtime: StreamRuntime
    private let httpClient: HTTPClient
    private let accountStore: AccountStore

    var route: Route = .loading

    var savedAccounts: [XboxAccount] = []
    var savedGamertags: [String: String] = [:]

    var account: XboxAccount?
    var gamertag: String = ""
    var avatarURL: URL?

    var consoles: [Console] = []
    var isLoadingConsoles = false
    var hasLoadedConsolesOnce = false
    var consolesError: String?
    var wakingConsoleIDs: Set<String> = []
    var startingConsoleID: String?

    var signInPhase: SignInPhase = .idle

    var streamSession: StreamSession?
    var streamError: String?

    @ObservationIgnored private var signInTask: Task<Void, Never>?

    init() {
        settings = SettingsStore()
        runtime = StreamRuntime()
        httpClient = HTTPClient()
        accountStore = AccountStore(
            microsoftClientID: AppConfig.microsoftClientID,
            secretStore: KeychainStore(keychainService: "\(AppConfig.bundleIdentifier).accounts"),
            httpClient: httpClient
        )
        controllerHub = ControllerHub(controllerRouting: .direct)
    }

    // MARK: - Launch

    func bootstrap() async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            gamertag = "kipbase"
            consoles = [
                Console(id: "F4000F6953A445A5", name: "客厅主机", consoleType: "XboxSeriesX", powerState: .connectedStandby),
                Console(id: "FD000A1B2C3D4E5F", name: "书房主机", consoleType: "XboxSeriesS", powerState: .on),
                Console(id: "E1000A1B2C3D4E01", name: "影音室主机", consoleType: "XboxOneX", powerState: .on),
                Console(id: "E2000A1B2C3D4E02", name: "卧室主机", consoleType: "XboxOneS", powerState: .connectedStandby),
                Console(id: "E3000A1B2C3D4E03", name: "备用主机", consoleType: "XboxOne", powerState: .off),
            ]
            hasLoadedConsolesOnce = true
            route = .signedIn
            return
        }
        #endif

        let restored = accountStore.restoreAccounts()
        savedAccounts = restored

        for saved in restored {
            savedGamertags[saved.xuid] = await saved.gamertag
        }

        guard !restored.isEmpty else {
            route = .signedOut
            return
        }

        if let first = restored.first {
            await signIn(as: first)
        } else {
            route = .signedOut
        }
    }

    func signIn(as account: XboxAccount) async {
        self.account = account
        gamertag = await account.gamertag
        avatarURL = cachedAvatarURL(forXUID: account.xuid)
        route = .signedIn
        await refreshProfile()
        await refreshConsoles()
    }

    func refreshProfile() async {
        guard let account else { return }

        do {
            let profile = try await XboxLiveClient(account: account, httpClient: httpClient).profile()

            let tag = profile.gamertag.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tag.isEmpty {
                gamertag = tag
            }
            if let pictureURL = profile.pictureURL {
                let sized = Self.avatarURL(pictureURL, size: 128) ?? pictureURL
                avatarURL = sized
                cacheAvatarURL(sized, forXUID: account.xuid)
            }
        } catch {
            #if DEBUG
            print("[KipDeck] profile fetch failed: \(error)")
            #endif
        }
    }

    private static func avatarURL(_ url: URL, size: Int) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "format" || $0.name == "w" || $0.name == "h" }
        items.append(contentsOf: [
            URLQueryItem(name: "format", value: "png"),
            URLQueryItem(name: "w", value: String(size)),
            URLQueryItem(name: "h", value: String(size)),
        ])
        components.queryItems = items
        return components.url
    }

    private static let avatarDefaultsKey = "profile.avatarURLs"

    private func cachedAvatarURL(forXUID xuid: String) -> URL? {
        guard let raw = UserDefaults.standard.dictionary(forKey: Self.avatarDefaultsKey)?[xuid] as? String else {
            return nil
        }
        return URL(string: raw)
    }

    private func cacheAvatarURL(_ url: URL, forXUID xuid: String) {
        var dict = UserDefaults.standard.dictionary(forKey: Self.avatarDefaultsKey) as? [String: String] ?? [:]
        dict[xuid] = url.absoluteString
        UserDefaults.standard.set(dict, forKey: Self.avatarDefaultsKey)
    }

    // MARK: - Sign in (device code, browser)

    func beginSignIn() {
        signInTask?.cancel()
        signInPhase = .starting

        signInTask = Task { [weak self] in
            guard let self else { return }

            do {
                let prompt = try await self.accountStore.beginSignIn()
                guard !Task.isCancelled else { return }

                self.signInPhase = .waiting(prompt)
                NSWorkspace.shared.open(prompt.verificationURLComplete)

                let newAccount = try await self.accountStore.completeSignIn(prompt)
                guard !Task.isCancelled else { return }

                self.signInPhase = .idle
                self.savedAccounts = self.accountStore.restoreAccounts()
                self.savedGamertags[newAccount.xuid] = await newAccount.gamertag
                await self.signIn(as: newAccount)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    self.signInPhase = .idle
                } else {
                    self.signInPhase = .failed(Self.message(for: error))
                }
            }
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        signInTask = nil
        signInPhase = .idle
    }

    func clearSignInFailure() {
        if case .failed = signInPhase {
            signInPhase = .idle
        }
    }

    func openVerificationPage(for prompt: DeviceCodePrompt) {
        NSWorkspace.shared.open(prompt.verificationURLComplete)
    }

    func signOut() {
        guard let account else { return }

        try? accountStore.signOut(xuid: account.xuid)
        streamSession?.disconnect()
        streamSession = nil
        self.account = nil
        gamertag = ""
        avatarURL = nil
        consoles = []
        consolesError = nil
        hasLoadedConsolesOnce = false
        savedAccounts = accountStore.restoreAccounts()
        signInPhase = .idle
        route = .signedOut
    }

    // MARK: - Consoles

    func refreshConsoles() async {
        guard let account, !isLoadingConsoles else { return }

        isLoadingConsoles = true
        consolesError = nil
        defer {
            isLoadingConsoles = false
            hasLoadedConsolesOnce = true
        }

        do {
            let client = try await account.makeHomeClient(httpClient: httpClient)
            var list = try await client.consoles()

            if list.isEmpty {
                list = try await XboxLiveClient(account: account, httpClient: httpClient).consoles()
            }

            consoles = list
        } catch XboxAccountError.signInRequired {
            handleSignInExpired()
        } catch {
            consolesError = Self.message(for: error)
        }
    }

    func wake(_ console: Console) {
        guard let account, !wakingConsoleIDs.contains(console.id) else { return }

        wakingConsoleIDs.insert(console.id)

        Task { [weak self] in
            guard let self else { return }
            defer { self.wakingConsoleIDs.remove(console.id) }

            do {
                let live = XboxLiveClient(account: account, httpClient: self.httpClient)
                try await live.send(.wakeUp, to: console.id)

                // Poll for up to a minute until the console reports that it is on.
                for _ in 0..<30 {
                    try? await Task.sleep(for: .seconds(2))
                    await self.refreshConsoles()
                    if self.consoles.first(where: { $0.id == console.id })?.powerState == .on {
                        break
                    }
                }
            } catch {
                self.consolesError = "唤醒失败：\(Self.message(for: error))"
            }
        }
    }

    // MARK: - Streaming

    func startStream(_ console: Console) {
        guard let account, startingConsoleID == nil, streamSession == nil else { return }

        startingConsoleID = console.id

        Task { [weak self] in
            guard let self else { return }
            defer { self.startingConsoleID = nil }

            do {
                if self.settings.xboxPowerOnWhenStreaming, console.powerState != .on {
                    // Fully power on first when requested; otherwise stream-wake directly from standby.
                    let live = XboxLiveClient(account: account, httpClient: self.httpClient)
                    try? await live.send(.wakeUp, to: console.id)

                    for _ in 0..<15 {
                        try? await Task.sleep(for: .seconds(2))
                        guard !Task.isCancelled else { return }
                        let list = try? await account.makeHomeClient(httpClient: self.httpClient).consoles()
                        if list?.first(where: { $0.id == console.id })?.powerState == .on {
                            break
                        }
                    }

                    await self.refreshConsoles()
                }

                guard let renderer = StreamRenderer(keepsLastFrame: true) else {
                    self.consolesError = "当前设备不支持 Metal，无法渲染串流画面。"
                    return
                }

                renderer.setEnhancements(
                    RenderEnhancements(
                        isUpscaling: self.settings.metalFXUpscalingEnabled,
                        sharpening: Float(self.settings.sharpening),
                        fit: .fit,
                        isToneMappingHDR: self.settings.hdrToneMappingEnabled && HDRDisplaySupport.anyScreenSupportsHDR
                    )
                )

                let frameGenerationEnabled = self.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported
                renderer.setFrameGenerationEnabled(
                    forThirtyFPSGames: frameGenerationEnabled,
                    forSixtyFPSGames: frameGenerationEnabled
                )

                let client = try await account.makeHomeClient(httpClient: self.httpClient)
                let target = StreamTarget.console(id: console.id, name: console.name)
                let qualityOption = self.settings.defaultQuality(for: .xbox)
                let options = StreamOptions(
                    quality: qualityOption.streamQuality,
                    isResolutionFixed: qualityOption.isResolutionFixed,
                    maxBitrateKbps: self.settings.xboxMaxBitrate.maxBitrateKbps,
                    codecPreference: self.settings.xboxCodecPreference.streamPreference,
                    gameLocale: "en-US",
                    clientAppInstallID: self.settings.clientAppInstallID,
                    touchCapabilities: nil,
                    idleKeepAliveLimit: nil
                )

                let session = StreamSession(
                    console: console,
                    client: client,
                    target: target,
                    options: options,
                    account: account,
                    renderer: renderer,
                    runtime: self.runtime,
                    controllerHub: self.controllerHub,
                    rumbleEnabled: { [weak self] in self?.settings.rumbleEnabled ?? true },
                    onEnd: { [weak self] reason in self?.streamDidEnd(reason) }
                )

                self.streamSession = session
                session.start()
            } catch XboxAccountError.signInRequired {
                self.handleSignInExpired()
            } catch {
                self.consolesError = "无法开始串流：\(Self.message(for: error))"
            }
        }
    }

    private func streamDidEnd(_ reason: StreamEndReason) {
        streamSession = nil

        if case .failed(let message) = reason {
            streamError = message
        }
    }

    func dismissStreamError() {
        streamError = nil
    }

    // MARK: - Helpers

    private func handleSignInExpired() {
        streamSession?.disconnect()
        streamSession = nil
        account = nil
        gamertag = ""
        consoles = []
        route = .signedOut
        signInPhase = .failed("登录已过期，请重新登录。")
    }

    static func message(for error: Error) -> String {
        switch error {
        case let error as GSSVSessionError:
            switch error {
            case let .failed(code, message):
                return [code, message].compactMap { $0 }.joined(separator: "：")
            case let .timedOut(resource):
                return "等待 \(resource) 超时"
            case let .malformedResponse(detail):
                return "服务返回了无法解析的数据（\(detail)）"
            }
        case let error as DeviceCodeError:
            switch error {
            case .expired: return "授权码已过期，请重试。"
            case .declined: return "授权被拒绝。"
            case let .server(code, description): return "\(code)：\(description)"
            }
        case let error as XboxAccountError:
            switch error {
            case .signInRequired: return "需要重新登录 Microsoft 账号。"
            case .cloudGamingUnavailable: return "当前账号未开通云游戏。"
            }
        default:
            return error.localizedDescription
        }
    }
}