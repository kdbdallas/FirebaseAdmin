import Foundation
@testable import FirebaseAdmin

final class FakeTokenProvider: AccessTokenProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var _forcedRefreshes = 0
    private var _unauthenticatedReports = 0

    var forcedRefreshes: Int { lock.withLock { _forcedRefreshes } }
    var unauthenticatedReports: Int { lock.withLock { _unauthenticatedReports } }

    func accessToken(forceRefresh: Bool) async throws -> String {
        lock.withLock {
            if forceRefresh { _forcedRefreshes += 1 }
            return "T\(_forcedRefreshes + 1)"
        }
    }

    func reportUnauthenticated() async {
        lock.withLock { _unauthenticatedReports += 1 }
    }
}
