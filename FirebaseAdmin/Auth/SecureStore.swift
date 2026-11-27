import Foundation
import Security

protocol SecureStore: Sendable {
    func loadAll() throws -> [StoredAccount]
    func save(_ a: StoredAccount) throws
    func delete(id: String) throws
}

struct KeychainError: Error, Equatable { let status: OSStatus }

struct KeychainStore: SecureStore {
    let service: String

    init(service: String = "FirebaseAdmin.googleAccounts") { self.service = service }

    private func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrSynchronizable as String: kSecAttrSynchronizableAny]
    }

    func loadAll() throws -> [StoredAccount] {
        var q = baseQuery()
        q[kSecMatchLimit as String] = kSecMatchLimitAll
        q[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        let items = (result as? [Data]) ?? []
        return items.compactMap { try? JSONDecoder().decode(StoredAccount.self, from: $0) }
    }

    func save(_ a: StoredAccount) throws {
        let data = try JSONEncoder().encode(a)
        var query = baseQuery()
        query[kSecAttrAccount as String] = a.account.id
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = query
        add[kSecAttrSynchronizable as String] = true
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        add[kSecValueData as String] = data
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete(id: String) throws {
        var q = baseQuery()
        q[kSecAttrAccount as String] = id
        let status = SecItemDelete(q as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
