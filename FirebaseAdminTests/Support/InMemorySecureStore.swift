import Foundation
@testable import FirebaseAdmin

final class InMemorySecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: StoredAccount] = [:]
    private var loadError: (any Error)?

    /// Makes `loadAll` throw `error` (e.g. the Keychain is locked) until set back to nil.
    func failLoads(with error: (any Error)?) { lock.withLock { loadError = error } }

    func loadAll() throws -> [StoredAccount] {
        try lock.withLock {
            if let loadError { throw loadError }
            return items.values.sorted { $0.account.id < $1.account.id }
        }
    }
    func save(_ a: StoredAccount) throws { lock.withLock { items[a.account.id] = a } }
    func delete(id: String) throws { lock.withLock { _ = items.removeValue(forKey: id) } }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_000_000)
    func now() -> Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}
