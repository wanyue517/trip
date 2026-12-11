import Foundation
import Security

struct SessionTokens: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
}

actor KeychainTokenStore {
    private let service: String

    init(service: String) {
        self.service = service
    }

    func load(accountID: String) throws -> SessionTokens? {
        var query = identity(accountID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data else { throw KeychainError(status: errSecDecode) }
        return try JSONDecoder().decode(SessionTokens.self, from: data)
    }

    func save(_ tokens: SessionTokens, accountID: String) throws {
        let query = identity(accountID)
        let data = try JSONEncoder().encode(tokens)
        let attributes = [kSecValueData as String: data]
        let updated = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw KeychainError(status: updated) }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let inserted = SecItemAdd(item as CFDictionary, nil)
        if inserted == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        } else {
            try check(inserted)
        }
    }

    func delete(accountID: String) throws {
        let status = SecItemDelete(identity(accountID) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func identity(_ accountID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID,
        ]
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    struct KeychainError: Error {
        let status: OSStatus
    }
}
