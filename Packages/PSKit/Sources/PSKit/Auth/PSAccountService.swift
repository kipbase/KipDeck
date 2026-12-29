import Foundation

/// Coordinates PSN authentication, token refresh and persisted accounts.
///
/// This is the entry point KipDeck's UI layer will eventually call; it has no
/// SwiftUI or StreamKit dependency.
public actor PSAccountService {
    public let authClient: PSNAuthClient
    private let accountStore: any PSAccountStore
    private let consoleStore: (any PSConsoleStore)?

    public init(
        authClient: PSNAuthClient = PSNAuthClient(),
        accountStore: any PSAccountStore = PSKeychainAccountStore(),
        consoleStore: (any PSConsoleStore)? = PSKeychainConsoleStore()
    ) {
        self.authClient = authClient
        self.accountStore = accountStore
        self.consoleStore = consoleStore
    }

    /// Completes PSN sign-in from the pasted redirect URL and saves the account.
    public func signIn(
        redirectInput: String,
        deviceUniqueID: String = PSNDeviceIdentifier.generate(),
        now: Date = .now
    ) async throws -> PSNAccount {
        let account = try await authenticate(
            redirectInput: redirectInput,
            deviceUniqueID: deviceUniqueID,
            now: now
        )
        try accountStore.save(account)
        return account
    }

    /// Completes PSN sign-in without writing the account to the store yet.
    ///
    /// Onboarding uses this so an account only becomes persistent after at
    /// least one console has been paired to it.
    public func authenticate(
        redirectInput: String,
        deviceUniqueID: String = PSNDeviceIdentifier.generate(),
        now: Date = .now
    ) async throws -> PSNAccount {
        let result = try await authClient.signIn(
            redirectInput: redirectInput,
            deviceUniqueID: deviceUniqueID,
            now: now
        )
        let existing = try? accountStore.loadAccount(id: result.accountID)
        let profile = try? await authClient.fetchProfile(accessToken: result.tokens.accessToken)
        return PSNAccount(
            id: result.accountID,
            onlineID: profile?.onlineID ?? existing?.onlineID,
            avatarURL: profile?.avatarURL ?? existing?.avatarURL,
            tokens: result.tokens,
            deviceUniqueID: deviceUniqueID,
            createdAt: existing?.createdAt ?? now,
            updatedAt: now
        )
    }

    /// Persists an account returned by `authenticate` after onboarding succeeds.
    public func saveAccount(_ account: PSNAccount) throws {
        try accountStore.save(account)
    }

    /// Refreshes the PSN profile fields (online ID and avatar) for a saved account.
    public func refreshProfile(id: PSNAccountID) async throws -> PSNAccount {
        guard var account = try accountStore.loadAccount(id: id) else {
            throw PSNAuthError.missingField("account")
        }
        if account.tokens.isExpired() {
            account = try await refreshAccount(id: id)
        }
        if let profile = try? await authClient.fetchProfile(accessToken: account.tokens.accessToken) {
            if let onlineID = profile.onlineID, !onlineID.isEmpty {
                account.onlineID = onlineID
            }
            if let avatarURL = profile.avatarURL {
                account.avatarURL = avatarURL
            }
            account.updatedAt = .now
            try accountStore.save(account)
        }
        return account
    }

    public func accounts() throws -> [PSNAccount] {
        try accountStore.loadAccounts()
    }

    public func account(id: PSNAccountID) throws -> PSNAccount? {
        try accountStore.loadAccount(id: id)
    }

    /// Refreshes the access token when it is expired (or when `force` is true).
    public func refreshAccount(
        id: PSNAccountID,
        now: Date = .now,
        force: Bool = false
    ) async throws -> PSNAccount {
        guard var account = try accountStore.loadAccount(id: id) else {
            throw PSNAuthError.missingField("account")
        }
        if !force, !account.tokens.isExpired(at: now) {
            return account
        }
        account.tokens = try await authClient.refresh(account.tokens, now: now)
        account.updatedAt = now
        try accountStore.save(account)
        return account
    }

    public func removeAccount(id: PSNAccountID) throws {
        try accountStore.remove(id: id)
        if let consoleStore {
            for console in try consoleStore.loadConsoles(accountID: id) {
                try consoleStore.remove(id: console.id)
            }
        }
    }

    public func consoles(for accountID: PSNAccountID) throws -> [PSConsole] {
        guard let consoleStore else { return [] }
        return try consoleStore.loadConsoles(accountID: accountID)
    }

    /// Fetches the PS5 consoles linked to a saved PSN account. Refreshes the
    /// access token first when needed.
    public func remoteDevices(for accountID: PSNAccountID) async throws -> [PSNRemoteDevice] {
        let account = try await refreshAccount(id: accountID)
        return try await authClient.fetchRemoteDevices(accessToken: account.tokens.accessToken)
    }

    public func saveConsole(_ console: PSConsole) throws {
        try consoleStore?.save(console)
    }
}