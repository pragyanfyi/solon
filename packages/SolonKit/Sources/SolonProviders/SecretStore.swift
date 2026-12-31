import Foundation
import Security

/// Keeps keys and tokens. A protocol, so that tests never touch the user's Keychain.
public protocol SecretStore: Sendable {
    func read(_ name: String) throws -> Data?
    func write(_ data: Data, for name: String) throws
    func delete(_ name: String) throws
}

/// The user's login Keychain. Calls can wait for the user to unlock it, so do not make them
/// on the main actor.
public struct KeychainStore: SecretStore {
    public struct Failure: LocalizedError, Equatable {
        public let status: OSStatus
        public var errorDescription: String? {
            "Solon could not use the Keychain (\(status)). Unlock it and try again."
        }
    }

    private let service: String

    public init(service: String = "com.pragyanfyi.solon") {
        self.service = service
    }

    private func query(_ name: String) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: name,
        ]
    }

    public func read(_ name: String) throws -> Data? {
        var query = query(name)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Failure(status: status) }
        return result as? Data
    }

    public func write(_ data: Data, for name: String) throws {
        let changes: [CFString: Any] = [kSecValueData: data]
        var status = SecItemUpdate(query(name) as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(name)
            item[kSecValueData] = data
            item[kSecAttrLabel] = "Solon"
            // Tokens belong to this Mac, so they must not sync to other devices.
            item[kSecAttrSynchronizable] = false
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete(_ name: String) throws {
        let status = SecItemDelete(query(name) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure(status: status)
        }
    }
}
