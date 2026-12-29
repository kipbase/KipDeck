import Foundation

public protocol PSAccountStore: Sendable {
    func loadAccounts() throws -> [PSNAccount]
    func loadAccount(id: PSNAccountID) throws -> PSNAccount?
    func save(_ account: PSNAccount) throws
    func remove(id: PSNAccountID) throws
}

/// Stores each PSN account (including OAuth tokens) as its own Keychain item.
public final class PSKeychainAccountStore: PSAccountStore, @unchecked Sendable {
    public static let defaultService = "com.kipbase.KipDeck.pskit.accounts"

    private let store: PSKeychainStore<PSNAccount>

    public init(service: String = PSKeychainAccountStore.defaultService) {
        self.store = PSKeychainStore(service: service)
    }

    public func loadAccounts() throws -> [PSNAccount] {
        try store.loadAll().sorted { $0.updatedAt > $1.updatedAt }
    }

    public func loadAccount(id: PSNAccountID) throws -> PSNAccount? {
        try store.load(id: id.base64)
    }

    public func save(_ account: PSNAccount) throws {
        var updated = account
        updated.updatedAt = .now
        try store.save(updated, id: updated.id.base64)
    }

    public func remove(id: PSNAccountID) throws {
        try store.delete(id: id.base64)
    }
}

/// In-memory store for tests and UI mock mode.
public final class InMemoryPSAccountStore: PSAccountStore, @unchecked Sendable {
    private let lock = NSLock()
    private var accounts: [PSNAccountID: PSNAccount] = [:]

    public init(accounts: [PSNAccount] = []) {
        for account in accounts {
            self.accounts[account.id] = account
        }
    }

    public func loadAccounts() throws -> [PSNAccount] {
        lock.lock()
        defer { lock.unlock() }
        return accounts.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func loadAccount(id: PSNAccountID) throws -> PSNAccount? {
        lock.lock()
        defer { lock.unlock() }
        return accounts[id]
    }

    public func save(_ account: PSNAccount) throws {
        lock.lock()
        defer { lock.unlock() }
        accounts[account.id] = account
    }

    public func remove(id: PSNAccountID) throws {
        lock.lock()
        defer { lock.unlock() }
        accounts[id] = nil
    }
}