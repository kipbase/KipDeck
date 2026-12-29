import Foundation

public protocol PSConsoleStore: Sendable {
    func loadConsoles() throws -> [PSConsole]
    func loadConsoles(accountID: PSNAccountID) throws -> [PSConsole]
    func loadConsole(id: String) throws -> PSConsole?
    func save(_ console: PSConsole) throws
    func remove(id: String) throws
}

/// Stores registered consoles and their Remote Play credentials in the Keychain.
public final class PSKeychainConsoleStore: PSConsoleStore, @unchecked Sendable {
    public static let defaultService = "com.kipbase.KipDeck.pskit.consoles"

    private let store: PSKeychainStore<PSConsole>

    public init(service: String = PSKeychainConsoleStore.defaultService) {
        self.store = PSKeychainStore(service: service)
    }

    public func loadConsoles() throws -> [PSConsole] {
        try store.loadAll().sorted { $0.updatedAt > $1.updatedAt }
    }

    public func loadConsoles(accountID: PSNAccountID) throws -> [PSConsole] {
        try loadConsoles().filter { $0.accountID == accountID }
    }

    public func loadConsole(id: String) throws -> PSConsole? {
        try store.load(id: id)
    }

    public func save(_ console: PSConsole) throws {
        var updated = console
        updated.updatedAt = .now
        try store.save(updated, id: updated.id)
    }

    public func remove(id: String) throws {
        try store.delete(id: id)
    }
}

/// In-memory store for tests and UI mock mode.
public final class InMemoryPSConsoleStore: PSConsoleStore, @unchecked Sendable {
    private let lock = NSLock()
    private var consoles: [String: PSConsole] = [:]

    public init(consoles: [PSConsole] = []) {
        for console in consoles {
            self.consoles[console.id] = console
        }
    }

    public func loadConsoles() throws -> [PSConsole] {
        lock.lock()
        defer { lock.unlock() }
        return consoles.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func loadConsoles(accountID: PSNAccountID) throws -> [PSConsole] {
        try loadConsoles().filter { $0.accountID == accountID }
    }

    public func loadConsole(id: String) throws -> PSConsole? {
        lock.lock()
        defer { lock.unlock() }
        return consoles[id]
    }

    public func save(_ console: PSConsole) throws {
        lock.lock()
        defer { lock.unlock() }
        consoles[console.id] = console
    }

    public func remove(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        consoles[id] = nil
    }
}