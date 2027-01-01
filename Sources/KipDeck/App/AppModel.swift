import AppKit
import Foundation
import KipControllerTesterCore
import Observation
import PSKit
import StreamKit
import XboxKit

struct LinkedAccount: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let avatarURL: URL?
    var isCurrent: Bool = false
}

@MainActor
@Observable
final class AppModel {
    enum Route {
        case loading
        case signedOut
        case signedIn
        case playStationPairing
    }

    enum SignInPhase: Equatable {
        case idle
        case starting
        case waiting(DeviceCodePrompt)
        case failed(String)
    }

    enum PlayStationSignInPhase: Equatable {
        case idle
        case signingIn
        case failed(String)
    }

    let settings: SettingsStore
    let controllerHub: ControllerHub

    private let runtime: StreamRuntime
    private let httpClient: HTTPClient
    private let accountStore: AccountStore
    private let psAccountService: PSAccountService
    private let psWakeClient = PSLocalWakeClient()

    var route: Route = .loading

    var savedAccounts: [XboxAccount] = []
    var savedGamertags: [String: String] = [:]
    var psSavedAccounts: [PSNAccount] = []
    var activePlayStationAccountID: PSNAccountID?

    /// Accounts shown in the sidebar account lists.
    var xboxLinkedAccounts: [LinkedAccount] = []
    var playStationLinkedAccounts: [LinkedAccount] = []

    var account: XboxAccount?
    var gamertag: String = ""
    var avatarURL: URL?

    var consoles: [Console] = []
    var psConsoles: [PSConsole] = []
    var isLoadingConsoles = false
    var hasLoadedConsolesOnce = false
    var consolesError: String?
    var psConsolesError: String?

    /// A PSN account that is signed in but has not been written to the Keychain
    /// yet. The account is only kept if at least one PS5 is paired during onboarding.
    var pendingPSAccount: PSNAccount?
    var pendingPSDiscoveredConsoles: [PSDiscoveredConsole] = []
    var pendingPSRemoteDevices: [PSNRemoteDevice] = []
    var isScanningPendingPS = false
    var pendingPSScanFinished = false
    var wakingConsoleIDs: Set<String> = []
    var wakingPlayStationConsoleIDs: Set<String> = []
    /// Consoles that just ended a stream stay disabled briefly so the console has
    /// time to release its remote-play session before another connection starts.
    var coolingDownXboxConsoleIDs: Set<String> = []
    var coolingDownPlayStationConsoleIDs: Set<String> = []
    var startingConsoleID: String?

    var signInPhase: SignInPhase = .idle
    var psSignInPhase: PlayStationSignInPhase = .idle
    var isConfirmingXboxSignOut = false
    var isConfirmingPlayStationSignOut = false

    var streamSession: StreamSession?
    var psStreamPlayback: PSStreamPlayback?
    var streamError: String?

    @ObservationIgnored private var psHapticsOutput: DualSenseHapticsPlayer?
    @ObservationIgnored private var streamWindowController: StreamWindowController?
    @ObservationIgnored private var controllerTesterWindows: ControllerTesterWindowController?
    @ObservationIgnored private var achievementWindows: AchievementsWindowController?

    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var psSignInTask: Task<Void, Never>?
    @ObservationIgnored private var psPendingDeviceUniqueID: String?
    @ObservationIgnored private var reconnectCooldownTasks: [String: Task<Void, Never>] = [:]

    private static let reconnectCooldownDuration: Duration = .seconds(5)

    init() {
        settings = SettingsStore()
        runtime = StreamRuntime()
        httpClient = HTTPClient()
        accountStore = AccountStore(
            microsoftClientID: AppConfig.microsoftClientID,
            secretStore: KeychainStore(keychainService: "\(AppConfig.bundleIdentifier).accounts"),
            httpClient: httpClient
        )
        psAccountService = PSAccountService()
        controllerHub = ControllerHub(controllerRouting: .direct)
    }

    // MARK: - Embedded controller tester

    /// Items shown as cards on the 手柄 settings page.
    var controllerSettingsItems: [ControllerSettingsItem] {
        var items: [ControllerSettingsItem] = controllerHub.connectedControllers.map { controller in
            ControllerSettingsItem(
                id: ControllerHubInputProvider.deviceID(for: controller.id),
                name: controller.name,
                slot: controller.slot,
                batteryLevel: controller.batteryLevel,
                connected: controller,
                model: controllerModel(for: controller),
                previewMock: nil
            )
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            let l10n = AppLocalization(language: settings.language.resolved)
            let mocks: [(
                id: String,
                name: String,
                battery: Float,
                model: ControllerModel,
                make: @MainActor () -> MockControllerInputProvider
            )] = [
                ("mock-xsx", l10n.t("Xbox 无线手柄"), 0.82, .xboxSeriesX, {
                    let provider = MockControllerInputProvider.xboxSeriesX()
                    provider.demoStyle = .animated
                    return provider
                }),
                ("mock-dualsense", l10n.t("DualSense 无线手柄"), 0.64, .dualSense, {
                    let provider = MockControllerInputProvider.dualSense()
                    provider.demoStyle = .animated
                    return provider
                }),
                ("mock-switchpro", l10n.t("Nintendo Switch Pro 手柄"), 0.78, .switchPro, {
                    let provider = MockControllerInputProvider.switchPro()
                    provider.demoStyle = .animated
                    return provider
                }),
            ]
            let baseSlot = items.count
            for (index, mock) in mocks.enumerated() {
                items.append(
                    ControllerSettingsItem(
                        id: mock.id,
                        name: mock.name,
                        slot: UInt8(min(baseSlot + index, 3)),
                        batteryLevel: mock.battery,
                        connected: nil,
                        model: mock.model,
                        previewMock: ControllerSettingsItem.MockPreview(makeProvider: mock.make)
                    )
                )
            }
        }
        #endif

        return items
    }

    private func controllerModel(for controller: ConnectedController) -> ControllerModel? {
        guard let gcController = controllerHub.controller(for: controller.id) else { return nil }
        return GameControllerDeviceInspector.deviceInfo(for: gcController).model
    }

    /// Opens (or brings forward) the KipControllerTester window for one controller.
    func showControllerTester(for controller: ConnectedController) {
        if controllerTesterWindows == nil {
            controllerTesterWindows = ControllerTesterWindowController(model: self)
        }
        controllerTesterWindows?.show(for: controller)
    }

    /// Preview-mode only: opens the tester window with a mock provider.
    func showPreviewControllerTester(for item: ControllerSettingsItem) {
        guard let preview = item.previewMock else { return }
        if controllerTesterWindows == nil {
            controllerTesterWindows = ControllerTesterWindowController(model: self)
        }
        controllerTesterWindows?.showPreview(item: item, preview: preview)
    }

    /// Passes KipDeck's current language setting to the embedded tester UI.
    func syncControllerTesterLanguage() {
        KipControllerTesterCore.AppLanguage.setOverride(settings.language.testerLanguage)
        controllerTesterWindows?.updateLanguage(settings.language)
    }

    // MARK: - Achievements window

    /// Opens (or brings forward) the achievements window for one linked account.
    func showAchievements(for account: LinkedAccount) {
        if achievementWindows == nil {
            achievementWindows = AchievementsWindowController(model: self)
        }
        achievementWindows?.show(for: account)
    }

    /// Keeps open achievements windows in sync with KipDeck's language setting.
    func syncAchievementWindowsLanguage() {
        achievementWindows?.updateLanguage(settings.language)
    }

    #if DEBUG
    /// Debug helper: pulls real achievements for one saved account, stores the
    /// cache in Application Support, then opens the achievements window.
    func fetchAndCacheAchievements(for target: XboxAccount, account linked: LinkedAccount) async {
        let log: @Sendable (String) -> Void = { message in
            DiagnosticLog.log("achievements: \(message)")
        }
        log("fetch start xuid=\(target.xuid)")
        do {
            let fetcher = XboxAchievementFetcher(account: target, httpClient: httpClient, log: log)
            let cache = try await fetcher.fetch()
            try AchievementCacheStore.save(cache)
            log("saved \(cache.games.count) games to \(AchievementCacheStore.fileURL.path)")
            showAchievements(for: linked)
        } catch {
            log("fetch failed: \(error.localizedDescription)")
        }
    }
    #endif

    #if DEBUG
    private let mockXboxAccountIDs: Set<String> = ["xbox-mock-1", "xbox-mock-2"]

    private func configureMockData(platforms: String) {
        let xboxAccounts = [
            LinkedAccount(id: "xbox-mock-1", displayName: "kipbase", avatarURL: avatarURL, isCurrent: true),
            LinkedAccount(id: "xbox-mock-2", displayName: "NovaWolf", avatarURL: nil, isCurrent: false),
        ]
        let psAccounts = mockPlayStationAccounts()

        switch platforms {
        case "ps":
            xboxLinkedAccounts = []
            consoles = []
            playStationLinkedAccounts = psAccounts.map { entry in
                LinkedAccount(id: entry.id.base64, displayName: entry.name, avatarURL: nil, isCurrent: entry.id == psAccounts[0].id)
            }
            activePlayStationAccountID = psAccounts[0].id
            psConsoles = psAccounts[0].consoles
        case "both":
            xboxLinkedAccounts = xboxAccounts
            consoles = mockXboxConsoles(for: "xbox-mock-1")
            playStationLinkedAccounts = psAccounts.map { entry in
                LinkedAccount(id: entry.id.base64, displayName: entry.name, avatarURL: nil, isCurrent: entry.id == psAccounts[0].id)
            }
            activePlayStationAccountID = psAccounts[0].id
            psConsoles = psAccounts[0].consoles
        default:
            xboxLinkedAccounts = xboxAccounts
            consoles = mockXboxConsoles(for: "xbox-mock-1")
            playStationLinkedAccounts = []
            activePlayStationAccountID = nil
            psConsoles = []
        }
    }

    private func mockXboxConsoles(for accountID: String) -> [Console] {
        let living = localization.t("客厅主机")
        let study = localization.t("书房主机")
        let media = localization.t("影音室主机")
        let bedroom = localization.t("卧室主机")

        switch accountID {
        case "xbox-mock-1":
            return [
                Console(id: "F4000F6953A445A5", name: "kipbase · \(living)", consoleType: "XboxSeriesX", powerState: .connectedStandby),
                Console(id: "FD000A1B2C3D4E5F", name: "kipbase · \(study)", consoleType: "XboxSeriesS", powerState: .on),
                Console(id: "E1000A1B2C3D4E01", name: "kipbase · \(media)", consoleType: "XboxOneX", powerState: .on),
            ]
        case "xbox-mock-2":
            return [
                Console(id: "F4000F6953A445A6", name: "NovaWolf · \(living)", consoleType: "XboxSeriesX", powerState: .on),
                Console(id: "FD000A1B2C3D4E60", name: "NovaWolf · \(study)", consoleType: "XboxSeriesS", powerState: .connectedStandby),
                Console(id: "E2000A1B2C3D4E02", name: "NovaWolf · \(bedroom)", consoleType: "XboxOneS", powerState: .off),
            ]
        default:
            return []
        }
    }

    private func mockPlayStationAccounts() -> [(id: PSNAccountID, name: String, consoles: [PSConsole])] {
        let firstID = PSNAccountID(userID: 123_456_789)!
        let secondID = PSNAccountID(userID: 987_654_321)!

        let firstConsoles = [
            mockPSConsole(
                accountID: firstID,
                id: "ps5-sky-0001",
                name: "SkyRunner_PS · PS5",
                model: .playStation5,
                host: "192.168.1.50",
                mac: "AA:BB:CC:DD:EE:01",
                seed: 0x11
            ),
        ]

        let secondConsoles = [
            mockPSConsole(
                accountID: secondID,
                id: "ps5-night-0001",
                name: "NightRider_PS · PS5",
                model: .playStation5,
                host: "192.168.1.60",
                mac: "AA:BB:CC:DD:EE:11",
                seed: 0x21
            ),
        ]

        return [
            (firstID, "SkyRunner_PS", firstConsoles),
            (secondID, "NightRider_PS", secondConsoles),
        ]
    }

    private func mockPlayStationAccount(idBase64: String) -> (id: PSNAccountID, consoles: [PSConsole])? {
        guard let entry = mockPlayStationAccounts().first(where: { $0.id.base64 == idBase64 }) else {
            return nil
        }
        return (entry.id, entry.consoles)
    }

    private func mockPSConsole(
        accountID: PSNAccountID,
        id: String,
        name: String,
        model: PSConsoleModel,
        host: String,
        mac: String,
        seed: UInt8
    ) -> PSConsole {
        let registeredHost = PSRegisteredHost(
            serverMAC: mac,
            serverNickname: name,
            registrationKey: Data(repeating: seed, count: 16),
            keyType: 0,
            hostKey: Data(repeating: seed &+ 0x11, count: 16)
        )
        return PSConsole(
            id: id,
            accountID: accountID,
            name: name,
            model: model,
            hostAddress: host,
            macAddress: mac,
            registeredHost: registeredHost
        )
    }
    #endif

    // MARK: - Launch

    func bootstrap() async {
        DiagnosticLog.log("bootstrap start version=\(AppConfig.version)")
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            if ProcessInfo.processInfo.environment["KIPDECK_MOCK_SIGNED_OUT"] == "1" {
                route = .signedOut
                return
            }
            gamertag = "kipbase"
            let mockPlatforms = ProcessInfo.processInfo.environment["KIPDECK_MOCK_PLATFORMS"] ?? "xbox"
            configureMockData(platforms: mockPlatforms)
            hasLoadedConsolesOnce = true
            route = .signedIn
            if ProcessInfo.processInfo.environment["KIPDECK_MOCK_OPEN_ACHIEVEMENTS"] == "1",
               let account = xboxLinkedAccounts.first {
                showAchievements(for: account)
            }
            return
        }
        #endif

        let restored = accountStore.restoreAccounts()
        savedAccounts = restored

        for saved in restored {
            savedGamertags[saved.xuid] = await saved.gamertag
        }

        let restoredPSAccounts = (try? await psAccountService.accounts()) ?? []
        var refreshedPSAccounts = restoredPSAccounts
        for index in refreshedPSAccounts.indices {
            let psAccount = refreshedPSAccounts[index]
            if psAccount.onlineID?.isEmpty != false || psAccount.avatarURL == nil {
                if let refreshed = try? await psAccountService.refreshProfile(id: psAccount.id) {
                    refreshedPSAccounts[index] = refreshed
                }
            }
        }

        // An account without a paired console is not useful in a streaming-only
        // app. Drop stale accounts (for example from an interrupted onboarding).
        var validPSAccounts: [PSNAccount] = []
        for psAccount in refreshedPSAccounts {
            do {
                let storedConsoles = try await psAccountService.consoles(for: psAccount.id)
                if storedConsoles.contains(where: \.isRegistered) {
                    validPSAccounts.append(psAccount)
                } else {
                    try? await psAccountService.removeAccount(id: psAccount.id)
                }
            } catch {
                validPSAccounts.append(psAccount)
            }
        }
        psSavedAccounts = validPSAccounts
        if let activePS = validPSAccounts.first {
            activePlayStationAccountID = activePS.id
            rebuildPlayStationLinkedAccounts(activePSID: activePS.id)
        }

        guard !restored.isEmpty else {
            if let firstPS = validPSAccounts.first {
                activatePlayStationSession(firstPS)
            } else {
                route = .signedOut
            }
            return
        }

        if let first = restored.first {
            await signIn(as: first)
        } else {
            route = .signedOut
        }

        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_FETCH_ACHIEVEMENTS"] == "1",
           let target = savedAccounts.first,
           let linked = xboxLinkedAccounts.first(where: { $0.id == target.xuid }) {
            await fetchAndCacheAchievements(for: target, account: linked)
        }

        #endif
    }

    func signIn(as account: XboxAccount, preloadedConsoles: [Console]? = nil) async {
        self.account = account
        gamertag = await account.gamertag
        avatarURL = cachedAvatarURL(forXUID: account.xuid)
        route = .signedIn
        rebuildXboxLinkedAccounts(activeXUID: account.xuid)
        if let preloadedConsoles {
            consoles = preloadedConsoles
            hasLoadedConsolesOnce = true
        }
        await refreshProfile()
        await refreshConsoles()
    }

    /// Selects a different XBOX account without changing the selected PlayStation account.
    func selectXboxAccount(id: String) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            guard mockXboxAccountIDs.contains(id) else { return }
            for index in xboxLinkedAccounts.indices {
                xboxLinkedAccounts[index].isCurrent = xboxLinkedAccounts[index].id == id
            }
            consoles = mockXboxConsoles(for: id)
            consolesError = nil
            hasLoadedConsolesOnce = true
            return
        }
        #endif

        guard account?.xuid != id, let target = savedAccounts.first(where: { $0.xuid == id }) else {
            return
        }
        consoles = []
        consolesError = nil
        hasLoadedConsolesOnce = false
        await signIn(as: target)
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
            rebuildXboxLinkedAccounts(activeXUID: account.xuid)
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

    private func rebuildXboxLinkedAccounts(activeXUID: String?) {
        var entries = savedAccounts.map { saved in
            LinkedAccount(
                id: saved.xuid,
                displayName: savedGamertags[saved.xuid] ?? saved.xuid,
                avatarURL: cachedAvatarURL(forXUID: saved.xuid),
                isCurrent: saved.xuid == activeXUID
            )
        }
        if let account, !entries.contains(where: { $0.id == account.xuid }) {
            entries.insert(
                LinkedAccount(
                    id: account.xuid,
                    displayName: gamertag.isEmpty ? account.xuid : gamertag,
                    avatarURL: avatarURL,
                    isCurrent: true
                ),
                at: 0
            )
        }
        xboxLinkedAccounts = entries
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
                guard !Task.isCancelled else {
                    try? self.accountStore.signOut(xuid: newAccount.xuid)
                    return
                }

                let fetchedConsoles: [Console]
                do {
                    let homeClient = try await newAccount.makeHomeClient(httpClient: self.httpClient)
                    var list = try await homeClient.consoles()
                    if list.isEmpty {
                        list = try await XboxLiveClient(account: newAccount, httpClient: self.httpClient).consoles()
                    }
                    fetchedConsoles = list
                } catch {
                    try? self.accountStore.signOut(xuid: newAccount.xuid)
                    self.savedAccounts = self.accountStore.restoreAccounts()
                    if Task.isCancelled || error is CancellationError {
                        self.signInPhase = .idle
                    } else {
                        self.signInPhase = .failed(
                            self.localization.f(
                                "无法获取该 XBOX 账号的主机列表，账号未保存：%@",
                                Self.message(for: error, localization: self.localization)
                            )
                        )
                    }
                    return
                }

                guard !fetchedConsoles.isEmpty else {
                    try? self.accountStore.signOut(xuid: newAccount.xuid)
                    self.savedAccounts = self.accountStore.restoreAccounts()
                    self.signInPhase = .failed(self.localization.t("这个 XBOX 账号下没有可用的主机，账号未保存。"))
                    return
                }

                self.signInPhase = .idle
                self.savedAccounts = self.accountStore.restoreAccounts()
                self.savedGamertags[newAccount.xuid] = await newAccount.gamertag
                await self.signIn(as: newAccount, preloadedConsoles: fetchedConsoles)
            } catch {
                if Task.isCancelled || error is CancellationError {
                    self.signInPhase = .idle
                } else {
                    self.signInPhase = .failed(Self.message(for: error, localization: localization))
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

    // MARK: - Sign in (PlayStation / PSN)

    func openPlayStationLoginPage() {
        let deviceUniqueID = psPendingDeviceUniqueID ?? PSNDeviceIdentifier.generate()
        psPendingDeviceUniqueID = deviceUniqueID
        let url = PSNAuthConfiguration.remotePlay.makeAuthorizationURL(deviceUniqueID: deviceUniqueID)
        NSWorkspace.shared.open(url)
    }

    func beginPlayStationSignIn(redirectInput: String) {
        let input = redirectInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            psSignInPhase = .failed(localization.t("请先粘贴登录后地址栏中的完整链接。"))
            return
        }

        psSignInTask?.cancel()
        psSignInPhase = .signingIn

        let deviceUniqueID = psPendingDeviceUniqueID ?? PSNDeviceIdentifier.generate()
        psPendingDeviceUniqueID = deviceUniqueID

        psSignInTask = Task { [weak self] in
            guard let self else { return }

            do {
                let newAccount = try await self.psAccountService.authenticate(
                    redirectInput: input,
                    deviceUniqueID: deviceUniqueID
                )
                guard !Task.isCancelled else { return }

                self.psSignInPhase = .idle
                self.psPendingDeviceUniqueID = nil
                self.pendingPSAccount = newAccount
                self.pendingPSDiscoveredConsoles = []
                self.pendingPSRemoteDevices = []
                self.pendingPSScanFinished = false
                self.isScanningPendingPS = false
                self.route = .playStationPairing
            } catch {
                if Task.isCancelled || error is CancellationError {
                    self.psSignInPhase = .idle
                } else {
                    self.psSignInPhase = .failed(Self.message(for: error, localization: localization))
                }
            }
        }
    }

    func cancelPlayStationSignIn() {
        psSignInTask?.cancel()
        psSignInTask = nil
        psPendingDeviceUniqueID = nil
        psSignInPhase = .idle
    }

    func clearPlayStationSignInFailure() {
        if case .failed = psSignInPhase {
            psSignInPhase = .idle
        }
    }

    /// Looks for PS5 candidates for the temporary account that just signed in.
    /// Results stay in the pairing flow and are never written to the main list.
    func scanPendingPlayStationCandidates() async {
        guard let pending = pendingPSAccount else { return }
        isScanningPendingPS = true
        pendingPSScanFinished = false
        pendingPSDiscoveredConsoles = []
        pendingPSRemoteDevices = []

        defer {
            if pendingPSAccount?.id == pending.id {
                isScanningPendingPS = false
                pendingPSScanFinished = true
            }
        }

        do {
            var account = pending
            if account.tokens.isExpired() {
                account.tokens = try await psAccountService.authClient.refresh(account.tokens)
                guard !Task.isCancelled, pendingPSAccount?.id == account.id else { return }
                pendingPSAccount = account
            }
            let devices = try await psAccountService.authClient.fetchRemoteDevices(
                accessToken: account.tokens.accessToken
            )
            guard !Task.isCancelled, pendingPSAccount?.id == pending.id else { return }
            pendingPSRemoteDevices = devices.filter(\.remotePlayEnabled)
        } catch is CancellationError {
            return
        } catch {
            #if DEBUG
            print("[KipDeck] pending PSN device fetch failed: \(error)")
            #endif
        }

        guard !Task.isCancelled else { return }
        do {
            let client = PSLocalDiscoveryClient(
                timeout: .seconds(3.5),
                models: [.playStation5]
            )
            let discovered = try await client.discover(timeout: .seconds(3.5))
            guard !Task.isCancelled, pendingPSAccount?.id == pending.id else { return }
            pendingPSDiscoveredConsoles = discovered
        } catch is CancellationError {
            return
        } catch {
            #if DEBUG
            print("[KipDeck] pending PlayStation LAN discovery failed: \(error)")
            #endif
        }
    }

    /// Pairs a console with the temporary PSN account. Only after this succeeds
    /// are the account and console persisted and the main window entered.
    func registerPendingPlayStationConsole(host: String, pin: String) async throws -> PSConsole {
        guard let pending = pendingPSAccount else {
            throw PSStreamError.authenticationRequired
        }
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPIN = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        let service = PSLocalRegistrationService(timeout: .seconds(6))
        let registered = try await service.register(
            PSRegistrationRequest(
                model: .playStation5,
                host: trimmedHost,
                pin: trimmedPIN,
                psnAccountID: pending.id
            )
        )
        return try await finishPendingPlayStationRegistration(
            registered: registered,
            account: pending,
            hostAddress: trimmedHost
        )
    }

    /// Pairs a PS5 through PSN hole-punching (remote registration) without
    /// requiring the console's 8-digit local PIN.
    func registerPendingPlayStationConsole(remoteDevice: PSNRemoteDevice, hostAddress: String?) async throws -> PSConsole {
        guard var pending = pendingPSAccount else {
            throw PSStreamError.authenticationRequired
        }
        if pending.tokens.isExpired() {
            pending.tokens = try await psAccountService.authClient.refresh(pending.tokens)
        }
        let service = PSRemoteRegistrationService()
        let registered = try await service.register(account: pending, device: remoteDevice)
        return try await finishPendingPlayStationRegistration(
            registered: registered,
            account: pending,
            hostAddress: hostAddress?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        )
    }

    private func finishPendingPlayStationRegistration(
        registered: PSRegisteredHost,
        account pending: PSNAccount,
        hostAddress: String?
    ) async throws -> PSConsole {
        let mac = registered.serverMAC
        let existingStored = (try? await psAccountService.consoles(for: pending.id)) ?? []
        var registeredConsoles = existingStored.filter(\.isRegistered)

        let console: PSConsole
        if let index = registeredConsoles.firstIndex(where: { existing in
            let sameMAC = existing.macAddress?.caseInsensitiveCompare(mac) == .orderedSame
            let sameHost = hostAddress.map { existing.hostAddress == $0 } ?? false
            return sameMAC || sameHost
        }) {
            var updated = registeredConsoles[index]
            updated.registeredHost = registered
            updated.macAddress = mac
            if let hostAddress, !hostAddress.isEmpty {
                updated.hostAddress = hostAddress
            }
            if !registered.serverNickname.isEmpty {
                updated.name = registered.serverNickname
            }
            updated.updatedAt = .now
            console = updated
            registeredConsoles[index] = updated
        } else {
            let stableID = "ps-" + mac.replacingOccurrences(of: ":", with: "")
            console = PSConsole(
                id: stableID,
                accountID: pending.id,
                name: registered.serverNickname.isEmpty ? "PlayStation 5" : registered.serverNickname,
                model: .playStation5,
                hostAddress: hostAddress,
                macAddress: mac,
                registeredHost: registered
            )
            registeredConsoles.append(console)
        }

        try await psAccountService.saveAccount(pending)
        try await psAccountService.saveConsole(console)

        if let index = psSavedAccounts.firstIndex(where: { $0.id == pending.id }) {
            psSavedAccounts[index] = pending
        } else {
            psSavedAccounts.append(pending)
        }
        activePlayStationAccountID = pending.id
        rebuildPlayStationLinkedAccounts(activePSID: pending.id)
        if account == nil {
            consoles = []
        }
        psConsoles = registeredConsoles.sorted { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
        psConsolesError = nil
        hasLoadedConsolesOnce = true

        pendingPSAccount = nil
        pendingPSDiscoveredConsoles = []
        pendingPSRemoteDevices = []
        pendingPSScanFinished = false
        isScanningPendingPS = false
        route = .signedIn
        return console
    }

    /// Leaves the mandatory pairing flow and discards the temporary account.
    func cancelPendingPlayStationPairing() {
        pendingPSAccount = nil
        pendingPSDiscoveredConsoles = []
        pendingPSRemoteDevices = []
        pendingPSScanFinished = false
        isScanningPendingPS = false
        psPendingDeviceUniqueID = nil
        psSignInPhase = .idle
        route = canReturnToMainFromLogin ? .signedIn : .signedOut
    }

    private func activatePlayStationSession(_ psAccount: PSNAccount) {
        activePlayStationAccountID = psAccount.id
        rebuildPlayStationLinkedAccounts(activePSID: psAccount.id)
        if account == nil {
            consoles = []
            hasLoadedConsolesOnce = false
        }
        route = .signedIn
        Task { [weak self] in
            await self?.refreshConsoles()
        }
    }

    /// Selects a different PSN account without changing the selected XBOX account.
    func selectPlayStationAccount(idBase64: String) async {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            guard let mock = mockPlayStationAccount(idBase64: idBase64) else { return }
            for index in playStationLinkedAccounts.indices {
                playStationLinkedAccounts[index].isCurrent = playStationLinkedAccounts[index].id == idBase64
            }
            activePlayStationAccountID = mock.id
            psConsoles = mock.consoles
            psConsolesError = nil
            hasLoadedConsolesOnce = true
            return
        }
        #endif

        guard let target = psSavedAccounts.first(where: { $0.id.base64 == idBase64 }),
              activePlayStationAccountID != target.id else {
            return
        }
        activePlayStationAccountID = target.id
        rebuildPlayStationLinkedAccounts(activePSID: target.id)
        psConsoles = []
        psConsolesError = nil
        await refreshPlayStationConsoles(accountID: target.id)
    }

    private func rebuildPlayStationLinkedAccounts(activePSID: PSNAccountID?) {
        playStationLinkedAccounts = psSavedAccounts.map { saved in
            let onlineID = saved.onlineID?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (onlineID?.isEmpty == false ? onlineID : nil) ?? localization.t("PSN 账号")
            return LinkedAccount(
                id: saved.id.base64,
                displayName: displayName,
                avatarURL: saved.avatarURL,
                isCurrent: saved.id == activePSID
            )
        }
    }

    // MARK: - Add account / PlayStation sign-out

    var canReturnToMainFromLogin: Bool {
        !savedAccounts.isEmpty || !psSavedAccounts.isEmpty
    }

    func beginAddingAccount() {
        cancelSignIn()
        cancelPlayStationSignIn()
        pendingPSAccount = nil
        pendingPSDiscoveredConsoles = []
        pendingPSRemoteDevices = []
        pendingPSScanFinished = false
        isScanningPendingPS = false
        route = .signedOut
    }

    func cancelAddingAccount() {
        guard canReturnToMainFromLogin else { return }
        route = .signedIn
    }

    func requestXboxSignOut() {
        isConfirmingXboxSignOut = true
    }

    func cancelXboxSignOut() {
        isConfirmingXboxSignOut = false
    }

    func confirmXboxSignOut() {
        isConfirmingXboxSignOut = false
        signOut()
    }

    func requestPlayStationSignOut() {
        isConfirmingPlayStationSignOut = true
    }

    func cancelPlayStationSignOut() {
        isConfirmingPlayStationSignOut = false
    }

    func confirmPlayStationSignOut() {
        isConfirmingPlayStationSignOut = false
        Task { [weak self] in
            await self?.signOutPlayStationAccount()
        }
    }

    private func signOutPlayStationAccount() async {
        guard let accountID = activePlayStationAccountID else { return }

        do {
            // PSAccountService.removeAccount deletes both the PSN account and its stored consoles.
            try await psAccountService.removeAccount(id: accountID)
        } catch {
            #if DEBUG
            print("[KipDeck] PlayStation sign-out failed: \(error)")
            #endif
        }

        psSavedAccounts.removeAll { $0.id == accountID }
        psConsoles.removeAll { $0.accountID == accountID }

        if let nextPS = psSavedAccounts.first {
            activePlayStationAccountID = nextPS.id
            rebuildPlayStationLinkedAccounts(activePSID: nextPS.id)
            await refreshPlayStationConsoles(accountID: nextPS.id)
        } else {
            activePlayStationAccountID = nil
            rebuildPlayStationLinkedAccounts(activePSID: nil)
            psConsoles = []
            psConsolesError = nil

            if account == nil {
                consoles = []
                hasLoadedConsolesOnce = false
                route = .signedOut
            }
        }
    }

    func signOut() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            route = .signedOut
            return
        }
        #endif

        guard let account else { return }

        try? accountStore.signOut(xuid: account.xuid)
        streamSession?.disconnect()
        streamSession = nil
        psStreamPlayback?.disconnect()
        psStreamPlayback = nil
        closeStreamWindow()
        clearReconnectCooldowns()
        self.account = nil
        gamertag = ""
        avatarURL = nil
        consoles = []
        consolesError = nil
        savedAccounts = accountStore.restoreAccounts()
        xboxLinkedAccounts = []
        signInPhase = .idle

        if let psAccountID = activePlayStationAccountID ?? psSavedAccounts.first?.id {
            activePlayStationAccountID = psAccountID
            rebuildPlayStationLinkedAccounts(activePSID: psAccountID)
            hasLoadedConsolesOnce = true
            route = .signedIn
            Task { [weak self] in
                await self?.refreshPlayStationConsoles(accountID: psAccountID)
            }
        } else {
            hasLoadedConsolesOnce = false
            route = .signedOut
        }
    }

    // MARK: - Consoles

    func refreshConsoles() async {
        guard !isLoadingConsoles else { return }

        isLoadingConsoles = true
        consolesError = nil
        psConsolesError = nil
        defer {
            isLoadingConsoles = false
            hasLoadedConsolesOnce = true
        }

        if account != nil {
            await loadXboxConsoles()
        }

        if let psAccountID = activePlayStationAccountID {
            await refreshPlayStationConsoles(accountID: psAccountID)
        }
    }

    private func loadXboxConsoles() async {
        guard let account else { return }

        do {
            let client = try await account.makeHomeClient(httpClient: httpClient)
            var list = try await client.consoles()

            if list.isEmpty {
                list = try await XboxLiveClient(account: account, httpClient: httpClient).consoles()
            }

            consoles = list
            DiagnosticLog.log("xbox consoles loaded count=\(list.count)")
        } catch XboxAccountError.signInRequired {
            DiagnosticLog.log("xbox consoles load failed: sign-in required")
            handleSignInExpired()
        } catch {
            let message = Self.message(for: error, localization: localization)
            consolesError = message
            DiagnosticLog.log("xbox consoles load failed: \(message)")
        }
    }

    /// Updates the local display name and network address of a paired PS console.
    /// Returns a localized error message, or nil after saving successfully.
    func updatePlayStationConsole(id: String, name: String, host: String) async -> String? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            return localization.t("主机名称不能为空。")
        }
        guard Self.isValidConsoleHost(trimmedHost) else {
            return localization.t("请输入有效的 IP 地址或主机名。")
        }
        guard let index = psConsoles.firstIndex(where: { $0.id == id }) else {
            return localization.t("找不到要编辑的主机。")
        }

        var updated = psConsoles[index]
        updated.name = trimmedName
        updated.hostAddress = trimmedHost
        updated.updatedAt = .now

        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            psConsoles[index] = updated
            sortPlayStationConsoles()
            return nil
        }
        #endif

        do {
            try await psAccountService.saveConsole(updated)
            if let currentIndex = psConsoles.firstIndex(where: { $0.id == id }) {
                psConsoles[currentIndex] = updated
            }
            sortPlayStationConsoles()
            psConsolesError = nil
            return nil
        } catch {
            return localization.f(
                "保存主机失败：%@",
                Self.message(for: error, localization: localization)
            )
        }
    }

    private func sortPlayStationConsoles() {
        psConsoles.sort { lhs, rhs in
            if lhs.name != rhs.name { return lhs.name < rhs.name }
            return lhs.id < rhs.id
        }
    }

    private static func isValidConsoleHost(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= 253 else { return false }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        if parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
            guard parts.count == 4 else { return false }
            return parts.allSatisfy { part in
                guard let number = Int(part), (0...255).contains(number) else { return false }
                return part == "0" || !part.hasPrefix("0")
            }
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-")
        return parts.allSatisfy { part in
            !part.isEmpty
                && part.count <= 63
                && !part.hasPrefix("-")
                && !part.hasSuffix("-")
                && part.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }

    private func refreshPlayStationConsoles(accountID: PSNAccountID) async {
        do {
            let stored = try await psAccountService.consoles(for: accountID)
            psConsoles = stored.filter(\.isRegistered).sorted { lhs, rhs in
                if lhs.name != rhs.name { return lhs.name < rhs.name }
                return lhs.id < rhs.id
            }
            DiagnosticLog.log("playstation consoles loaded count=\(psConsoles.count)")
        } catch {
            let message = localization.f(
                "扫描 PlayStation 主机失败：%@",
                Self.message(for: error, localization: localization)
            )
            psConsolesError = message
            DiagnosticLog.log("playstation consoles load failed: \(message)")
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
                    await self.loadXboxConsoles()
                    if self.consoles.first(where: { $0.id == console.id })?.powerState == .on {
                        break
                    }
                }
            } catch {
                self.consolesError = localization.f("唤醒失败：%@", Self.message(for: error, localization: localization))
            }
        }
    }

    @discardableResult
    func wakePlayStation(_ console: PSConsole) async -> Bool {
        guard !wakingPlayStationConsoleIDs.contains(console.id) else { return false }
        wakingPlayStationConsoleIDs.insert(console.id)
        defer { wakingPlayStationConsoleIDs.remove(console.id) }

        #if DEBUG
        if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] == "1" {
            try? await Task.sleep(for: .milliseconds(650))
            psConsolesError = nil
            return true
        }
        #endif

        do {
            try await psWakeClient.wake(console: console)
            psConsolesError = nil
            return true
        } catch {
            psConsolesError = localization.f(
                "唤醒失败：%@",
                Self.message(for: error, localization: localization)
            )
            return false
        }
    }

    // MARK: - Streaming

    func startStream(_ console: Console) {
        guard !coolingDownXboxConsoleIDs.contains(console.id) else { return }
        guard let account, startingConsoleID == nil, streamSession == nil, psStreamPlayback == nil else { return }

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

                    await self.loadXboxConsoles()
                }

                guard let renderer = StreamRenderer(keepsLastFrame: true) else {
                    self.consolesError = localization.t("当前设备不支持 Metal，无法渲染串流画面。")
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
                let requestedQuality = self.settings.defaultQuality(for: .xbox)
                // Xbox One family is not verified on real hardware yet; stay within
                // its H.264 / 1080p capabilities instead of requesting H.265/1440p.
                let qualityOption: ConsoleQualityOption = console.isXboxOneFamily && requestedQuality == .p1440
                    ? .p1080
                    : requestedQuality
                let codecPreference: StreamCodecPreference = console.isXboxOneFamily
                    ? .h264
                    : self.settings.xboxCodecPreference.streamPreference
                let options = StreamOptions(
                    quality: qualityOption.streamQuality,
                    isResolutionFixed: qualityOption.isResolutionFixed,
                    maxBitrateKbps: self.settings.xboxMaxBitrate.maxBitrateKbps,
                    codecPreference: codecPreference,
                    gameLocale: "en-US",
                    clientAppInstallID: self.settings.clientAppInstallID,
                    touchCapabilities: nil,
                    idleKeepAliveLimit: nil
                )
                DiagnosticLog.log(
                    "xbox stream starting model=\(console.consoleType) quality=\(qualityOption.rawValue) "
                        + "codec=\(String(describing: codecPreference)) "
                        + "bitrateKbps=\(self.settings.xboxMaxBitrate.maxBitrateKbps)"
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
                    onEnd: { [weak self] reason in
                        self?.streamDidEnd(reason, consoleID: console.id)
                    }
                )

                self.streamSession = session
                self.presentStreamWindow(title: console.name)
                session.start()
            } catch XboxAccountError.signInRequired {
                DiagnosticLog.log("xbox stream start failed: sign-in required")
                self.handleSignInExpired()
            } catch {
                let message = Self.message(for: error, localization: localization)
                self.consolesError = localization.f("无法开始串流：%@", message)
                DiagnosticLog.log("xbox stream start failed: \(message)")
            }
        }
    }

    func startPlayStationStream(_ console: PSConsole) {
        guard console.model == .playStation5 else {
            psConsolesError = localization.t("当前不支持 PS4 / PS4 Pro 串流，仅支持 PlayStation 5。")
            return
        }
        guard !coolingDownPlayStationConsoleIDs.contains(console.id) else { return }
        guard startingConsoleID == nil, psStreamPlayback == nil, streamSession == nil else { return }
        guard console.isRegistered else {
            psConsolesError = localization.t("请先配对这台 PlayStation 主机。")
            return
        }
        startingConsoleID = console.id

        Task { [weak self] in
            guard let self else { return }
            defer { self.startingConsoleID = nil }

            let host = console.hostAddress?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if ProcessInfo.processInfo.environment["KIPDECK_MOCK_UI"] != "1" {
            // A PS5 in rest mode refuses TCP 9295 until woken, so always send a wake packet first.
            do {
                try await self.psWakeClient.wake(console: console)
                self.psConsolesError = nil
            } catch {
                // Keep going: the console may already be awake even if the wake packet failed.
            }
            var ready = false
            for _ in 0..<30 {
                if Task.isCancelled { return }
                if PSStreamProbe.isStreamingPortOpen(host: host) {
                    ready = true
                    break
                }
                try? await Task.sleep(for: .seconds(1))
            }
            guard ready else {
                self.psConsolesError = self.localization.t("等待 PlayStation 主机开机超时，请确认主机已唤醒并开启“远程游玩”。")
                DiagnosticLog.log("playstation stream start failed: console not ready before timeout")
                return
            }
            }

            guard let renderer = StreamRenderer(keepsLastFrame: true) else {
                self.psConsolesError = localization.t("当前设备不支持 Metal，无法渲染串流画面。")
                return
            }
            let videoCodec = self.settings.resolvedPlayStationVideoCodec
            let maxBitrateKbps = UInt32(self.settings.playStationMaxBitrate.maxBitrateKbps)
            DiagnosticLog.log(
                "playstation stream starting model=\(console.model.rawValue) "
                    + "codec=\(String(describing: videoCodec)) bitrateKbps=\(maxBitrateKbps)"
            )
            let isToneMappingHDR =
                videoCodec == .h264
                && self.settings.playStationHDRToneMappingEnabled
                && HDRDisplaySupport.anyScreenSupportsHDR
            renderer.setEnhancements(
                RenderEnhancements(
                    isUpscaling: self.settings.metalFXUpscalingEnabled,
                    sharpening: Float(self.settings.sharpening),
                    fit: .fit,
                    isToneMappingHDR: isToneMappingHDR
                )
            )
            let frameGenerationEnabled = self.settings.frameGenerationEnabled && FrameGenerationSupport.isSupported
            renderer.setFrameGenerationEnabled(
                forThirtyFPSGames: frameGenerationEnabled,
                forSixtyFPSGames: frameGenerationEnabled
            )
            do {
                let hapticsOutput = DualSenseHapticsPlayer()
                hapticsOutput.setEnabled(self.settings.rumbleEnabled)
                self.psHapticsOutput?.stop()
                self.psHapticsOutput = hapticsOutput
                let audioDeviceUID = self.settings.playStationAudioOutputDeviceUID
                let playback = try PSStreamPlayback(
                    console: console,
                    renderer: renderer,
                    quality: self.settings.playStationDefaultQuality,
                    videoCodec: videoCodec,
                    maxBitrateKbps: maxBitrateKbps,
                    volume: Float(self.settings.playStationVolume),
                    audioOutputDeviceUID: audioDeviceUID.isEmpty ? nil : audioDeviceUID,
                    onRumble: { [weak self] left, right in
                        Task { @MainActor [weak self] in
                            guard let self, self.settings.rumbleEnabled else { return }
                            if left <= 0 && right <= 0 {
                                self.controllerHub.stopRumble()
                            } else {
                                self.controllerHub.playRumble(
                                    slot: 0,
                                    leftMotor: left,
                                    rightMotor: right,
                                    duration: .milliseconds(120)
                                )
                            }
                        }
                    },
                    onRawHaptics: { [weak hapticsOutput] data in
                        hapticsOutput?.receive(data) ?? false
                    },
                    onTriggerEffects: { [weak self] effects in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.controllerHub.applyTriggerEffects(
                                GamepadTriggerEffects(
                                    left: GamepadTriggerEffect(
                                        mode: effects.left.mode,
                                        parameters: effects.left.parameters
                                    ),
                                    right: GamepadTriggerEffect(
                                        mode: effects.right.mode,
                                        parameters: effects.right.parameters
                                    )
                                )
                            )
                        }
                    }
                ) { [weak self, weak hapticsOutput] error in
                    hapticsOutput?.stop()
                    self?.psHapticsOutput = nil
                    self?.controllerHub.stopRumble()
                    self?.controllerHub.clearTriggerEffects()
                    self?.controllerHub.setExtendedInputEnabled(false)
                    self?.controllerHub.gamepadRouter.setDestination(nil)
                    self?.psStreamPlayback = nil
                    self?.closeStreamWindow()
                    self?.beginReconnectCooldown(playStationConsoleID: console.id)
                    DiagnosticLog.log("playstation stream ended: \(error.map(String.init(describing:)) ?? "none")")
                    if let error {
                        self?.streamError = self?.localization.t(error) ?? error
                    }
                }
                self.controllerHub.setExtendedInputEnabled(true)
                self.controllerHub.gamepadRouter.setDestination { [weak playback] slot, state in
                    playback?.receiveGamepad(slot: slot, state: state)
                }
                self.psStreamPlayback = playback
                self.presentStreamWindow(title: console.name)
                playback.start()
            } catch {
                self.psHapticsOutput?.stop()
                self.psHapticsOutput = nil
                let message = Self.message(for: error, localization: self.localization)
                self.psConsolesError = self.localization.f("无法开始串流：%@", message)
                DiagnosticLog.log("playstation stream start failed: \(message)")
            }
        }
    }

    private func streamDidEnd(_ reason: StreamEndReason, consoleID: String) {
        DiagnosticLog.log("xbox stream ended: \(String(describing: reason))")
        streamSession = nil
        closeStreamWindow()
        beginReconnectCooldown(xboxConsoleID: consoleID)

        if case .failed(let message) = reason {
            streamError = message
        }
    }

    var hasActiveStream: Bool {
        streamSession != nil || psStreamPlayback != nil
    }

    func isXboxConsoleStreaming(_ id: String) -> Bool {
        streamSession?.console.id == id
    }

    func isPlayStationConsoleStreaming(_ id: String) -> Bool {
        psStreamPlayback?.console.id == id
    }

    func focusStreamWindow() {
        streamWindowController?.show()
    }

    /// Called when the user closes the stream window directly.
    func disconnectActiveStreamFromWindow() {
        if let streamSession {
            streamSession.disconnect()
        } else if let psStreamPlayback {
            psStreamPlayback.disconnect()
        }
    }

    func streamWindowDidClose(_ controller: StreamWindowController) {
        guard streamWindowController === controller else { return }
        streamWindowController = nil
    }

    private func presentStreamWindow(title: String) {
        if let controller = streamWindowController {
            controller.updateTitle(title)
            controller.show()
            return
        }
        let controller = StreamWindowController(model: self, title: title)
        streamWindowController = controller
        controller.show()
    }

    private func closeStreamWindow() {
        guard let controller = streamWindowController else { return }
        streamWindowController = nil
        controller.close()
    }

    func isXboxConsoleCoolingDown(_ id: String) -> Bool {
        coolingDownXboxConsoleIDs.contains(id)
    }

    func isPlayStationConsoleCoolingDown(_ id: String) -> Bool {
        coolingDownPlayStationConsoleIDs.contains(id)
    }

    private func beginReconnectCooldown(xboxConsoleID: String) {
        let taskKey = "xbox:\(xboxConsoleID)"
        reconnectCooldownTasks[taskKey]?.cancel()
        coolingDownXboxConsoleIDs.insert(xboxConsoleID)
        reconnectCooldownTasks[taskKey] = Task { [weak self] in
            try? await Task.sleep(for: Self.reconnectCooldownDuration)
            guard !Task.isCancelled else { return }
            self?.reconnectCooldownTasks[taskKey] = nil
            self?.coolingDownXboxConsoleIDs.remove(xboxConsoleID)
        }
    }

    private func beginReconnectCooldown(playStationConsoleID: String) {
        let taskKey = "ps:\(playStationConsoleID)"
        reconnectCooldownTasks[taskKey]?.cancel()
        coolingDownPlayStationConsoleIDs.insert(playStationConsoleID)
        reconnectCooldownTasks[taskKey] = Task { [weak self] in
            try? await Task.sleep(for: Self.reconnectCooldownDuration)
            guard !Task.isCancelled else { return }
            self?.reconnectCooldownTasks[taskKey] = nil
            self?.coolingDownPlayStationConsoleIDs.remove(playStationConsoleID)
        }
    }

    private func clearReconnectCooldowns() {
        reconnectCooldownTasks.values.forEach { $0.cancel() }
        reconnectCooldownTasks.removeAll()
        coolingDownXboxConsoleIDs.removeAll()
        coolingDownPlayStationConsoleIDs.removeAll()
    }

    func dismissStreamError() {
        streamError = nil
    }

    /// Keeps PS raw haptics output in sync with the rumble feedback setting.
    func setPlaybackRumbleEnabled(_ enabled: Bool) {
        psHapticsOutput?.setEnabled(enabled)
        if !enabled {
            controllerHub.stopRumble()
        }
    }

    // MARK: - Helpers

    private func handleSignInExpired() {
        streamSession?.disconnect()
        streamSession = nil
        closeStreamWindow()
        account = nil
        gamertag = ""
        avatarURL = nil
        consoles = []
        xboxLinkedAccounts = []
        route = .signedOut
        signInPhase = .failed(localization.t("登录已过期，请重新登录。"))
    }

    private var localization: AppLocalization {
        AppLocalization(language: settings.language.resolved)
    }

    static func message(for error: Error, localization: AppLocalization) -> String {
        switch error {
        case let error as GSSVSessionError:
            switch error {
            case let .failed(code, message):
                return [code, message].compactMap { $0 }.joined(separator: localization.t("："))
            case let .timedOut(resource):
                return localization.f("等待 %@ 超时", resource)
            case let .malformedResponse(detail):
                return localization.f("服务返回了无法解析的数据（%@）", detail)
            }
        case let error as DeviceCodeError:
            switch error {
            case .expired: return localization.t("授权码已过期，请重试。")
            case .declined: return localization.t("授权被拒绝。")
            case let .server(code, description): return localization.f("%@：%@", code, description)
            }
        case let error as XboxAccountError:
            switch error {
            case .signInRequired: return localization.t("需要重新登录 Microsoft 账号。")
            case .cloudGamingUnavailable: return localization.t("当前账号未开通云游戏。")
            }
        case let error as PSNRedirectParseError:
            switch error {
            case .emptyInput: return localization.t("请先粘贴登录后地址栏中的完整链接。")
            case .invalidURL: return localization.t("这个链接不是有效的登录回调地址。")
            case .unexpectedRedirect: return localization.t("这个链接不是 PlayStation Remote Play 的登录跳转地址。")
            case .missingCode: return localization.t("这个链接里没有授权码，请复制登录后的完整地址。")
            }
        case let error as PSNAuthError:
            switch error {
            case .invalidRedirect(let redirectError):
                return Self.message(for: redirectError, localization: localization)
            case .invalidResponse:
                return localization.t("PSN 服务返回了无法解析的数据。")
            case let .http(statusCode, message):
                return localization.f("PSN 登录失败（%@）：%@", String(statusCode), message)
            case .missingField(let field):
                return localization.f("PSN 响应缺少 %@。", field)
            case .invalidUserID(let value):
                return localization.f("PSN 返回了无效的用户 ID：%@", value)
            }
        case let error as PSRegistrationError:
            switch error {
            case let .searchFailed(message):
                if message.localizedCaseInsensitiveContains("resolve host")
                    || message.localizedCaseInsensitiveContains("Could not resolve") {
                    return localization.f("无法解析主机地址：%@", message)
                }
                if message.localizedCaseInsensitiveContains("No registration response") {
                    return localization.t("没有收到 PS5 的配对响应。请确认已打开“设置 → 系统 → 远程游玩 → 配对设备”页面，IP 地址正确，并且电脑能访问该地址。")
                }
                if message.localizedCaseInsensitiveContains("IPv4") {
                    return localization.t("请填写 PS5 的 IPv4 局域网地址。")
                }
                return localization.f("查找 PlayStation 主机失败：%@", message)
            case .invalidPIN:
                return localization.t("配对码必须是 8 位数字。")
            case .invalidConsolePIN:
                return localization.t("主机登录 PIN 必须是 4 位数字。")
            case let .unsupportedModel(model):
                return localization.f("当前仅支持 PS5 本地配对，不支持 %@。", model.rawValue)
            case .timedOut:
                return localization.t("连接 PS5 超时，请确认主机与电脑网络互通，并保持在配对页面。")
            case .cancelled:
                return localization.t("配对已取消。")
            case .connectionFailed(let message):
                return localization.f("连接 PS5 失败：%@", message)
            case let .invalidResponse(message):
                return localization.f("PS5 返回了无法解析的数据：%@", message)
            case let .serverRejected(code, reason):
                if let reason, !reason.isEmpty {
                    return localization.f("PS5 拒绝了配对请求（%@）：%@", String(code), reason)
                }
                return localization.f("PS5 拒绝了配对请求（%@）。请检查配对码是否仍然有效。", String(code))
            }
        case let error as PSStreamError:
            switch error {
            case .authenticationRequired:
                return localization.t("请先登录 PlayStation 账号。")
            case .connectionFailed(let message):
                return localization.f("连接 PS5 失败：%@", message)
            case .protocolViolation(let message):
                return localization.f("PlayStation 协议错误：%@", message)
            case .notImplemented(let feature):
                return localization.f("当前暂不支持：%@", feature)
            case .notRegistered:
                return localization.t("请先配对 PlayStation 主机。")
            case .remotePlayEnded:
                return localization.t("主机端已结束远程游玩。")
            case .cancelled:
                return localization.t("连接已取消。")
            }
        default:
            return error.localizedDescription
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
