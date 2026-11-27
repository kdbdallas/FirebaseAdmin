import Foundation
@testable import FirebaseAdmin

final class InMemorySecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: StoredAccount] = [:]

    func loadAll() throws -> [StoredAccount] {
        lock.withLock { items.values.sorted { $0.account.id < $1.account.id } }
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
