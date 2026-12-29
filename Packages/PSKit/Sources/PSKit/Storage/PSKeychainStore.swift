import Foundation
import Security

public enum PSKeychainError: Error, Sendable, LocalizedError {
    case unexpectedStatus(OSStatus)
    case invalidItemData

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error"
            return "Keychain error (\(status)): \(message)"
        case .invalidItemData:
            return "The stored PSKit data is damaged."
        }
    }
}

/// A small JSON-over-Keychain store. Each item is a generic password whose
/// account key is the caller-provided identifier.
final class PSKeychainStore<Item: Codable>: @unchecked Sendable {
    private let service: String
    private let lock = NSLock()

    init(service: String) {
        self.service = service
    }

    func loadAll() throws -> [Item] {
        // macOS 26 rejects kSecMatchLimitAll combined with kSecReturnData
        // with errSecParam (-50), so enumerate accounts first and read each
        // item's data separately.
        let ids = try allAccountIDs()
        var items: [Item] = []
        for id in ids {
            if let item = try load(id: id) {
                items.append(item)
            }
        }
        return items
    }

    private func allAccountIDs() throws -> [String] {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw PSKeychainError.unexpectedStatus(status)
        }
        guard let rows = result as? [[String: Any]] else {
            throw PSKeychainError.invalidItemData
        }
        return try rows.map { row in
            guard let account = row[kSecAttrAccount as String] as? String else {
                throw PSKeychainError.invalidItemData
            }
            return account
        }
    }

    func load(id: String) throws -> Item? {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw PSKeychainError.unexpectedStatus(status)
        }
        guard let data = result as? Data else {
            throw PSKeychainError.invalidItemData
        }
        return try JSONDecoder().decode(Item.self, from: data)
    }

    func save(_ item: Item, id: String) throws {
        let data = try JSONEncoder().encode(item)
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw PSKeychainError.unexpectedStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw PSKeychainError.unexpectedStatus(updateStatus)
        }
    }

    func delete(id: String) throws {
        lock.lock()
        defer { lock.unlock() }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PSKeychainError.unexpectedStatus(status)
        }
    }
}