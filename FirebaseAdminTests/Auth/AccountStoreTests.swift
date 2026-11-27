import Testing
import Foundation
@testable import FirebaseAdmin

private func makeJWT(sub: String, email: String, name: String? = "A") -> String {
    var obj: [String: String] = ["sub": sub, "email": email]
    if let name { obj["name"] = name }
    let data = try! JSONSerialization.data(withJSONObject: obj)
    let payload = data.base64EncodedString().replacingOccurrences(of: "=", with: "")
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    return "h.\(payload).s"
}

private actor FakeEndpoint: TokenEndpointing {
    var exchangeResults: [TokenResponse] = []
    var invalidGrantTokens: Set<String> = []
    private(set) var refreshCount = 0
    private(set) var revoked: [String] = []

    func queueExchange(_ r: TokenResponse) { exchangeResults.append(r) }
    func failRefresh(for token: String) { invalidGrantTokens.insert(token) }

    func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse {
        exchangeResults.removeFirst()
    }
    func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse {
        refreshCount += 1
        try await Task.sleep(for: .milliseconds(20))
        if invalidGrantTokens.contains(refreshToken) { throw AuthError.invalidGrant }
        return TokenResponse(accessToken: "AT-\(refreshCount)", expiresIn: 3600, refreshToken: nil, idToken: nil)
    }
    func revoke(token: String) async { revoked.append(token) }
}

private final class FakeAuthenticator: WebAuthenticating {
    var error: AuthError?
    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        if let error { throw error }
        let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "state" }?.value ?? ""
        return URL(string: "\(callbackScheme):/oauth2redirect?state=\(state)&code=C")!
    }
}

@MainActor @Suite struct AccountStoreTests {
    let secure = InMemorySecureStore()
    private let endpoint = FakeEndpoint()
    private let auth = FakeAuthenticator()
    let clock = TestClock()
    let defaults: UserDefaults
    let config = OAuthConfig(clientID: "1-a.apps.googleusercontent.com")

    init() {
        let suite = "AccountStoreTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeStore() -> AccountStore {
        let clock = self.clock
        return AccountStore(store: secure, endpoint: endpoint, authenticator: auth, config: config,
                            defaults: defaults, now: { clock.now() })
    }

    private func response(sub: String, email: String, refresh: String) -> TokenResponse {
        TokenResponse(accessToken: "A", expiresIn: 3600, refreshToken: refresh, idToken: makeJWT(sub: sub, email: email))
    }

    private func seed(_ id: String, email: String, refresh: String) throws {
        try secure.save(StoredAccount(account: .init(id: id, email: email, name: nil, pictureURL: nil), refreshToken: refresh))
    }

    @Test func addAccountStoresRefreshTokenAndActivates() async throws {
        await endpoint.queueExchange(response(sub: "42", email: "a@b.co", refresh: "R1"))
        let store = makeStore()
        _ = try await store.addAccount()
        #expect(store.accounts.map(\.email) == ["a@b.co"])
        #expect(store.activeAccountID == "42")
        #expect(try secure.loadAll() == [StoredAccount(account: .init(id: "42", email: "a@b.co", name: "A", pictureURL: nil), refreshToken: "R1")])
    }

    @Test func addingSameAccountTwiceReplacesToken() async throws {
        await endpoint.queueExchange(response(sub: "42", email: "a@b.co", refresh: "R1"))
        await endpoint.queueExchange(response(sub: "42", email: "a@b.co", refresh: "R2"))
        let store = makeStore()
        _ = try await store.addAccount()
        _ = try await store.addAccount()
        #expect(store.accounts.count == 1)
        #expect(try secure.loadAll().first?.refreshToken == "R2")
    }

    @Test func accessTokenIsCachedUntilNearExpiry() async throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        let store = makeStore()
        _ = try await store.accessToken(for: "42", forceRefresh: false)
        _ = try await store.accessToken(for: "42", forceRefresh: false)
        #expect(await endpoint.refreshCount == 1)
        clock.advance(3541)
        _ = try await store.accessToken(for: "42", forceRefresh: false)
        #expect(await endpoint.refreshCount == 2)
    }

    @Test func concurrentCallsShareOneRefresh() async throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        let store = makeStore()
        async let a = store.accessToken(for: "42", forceRefresh: false)
        async let b = store.accessToken(for: "42", forceRefresh: false)
        _ = try await (a, b)
        #expect(await endpoint.refreshCount == 1)
    }

    @Test func invalidGrantMarksOnlyThatAccount() async throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        try seed("43", email: "c@d.co", refresh: "R2")
        await endpoint.failRefresh(for: "R1")
        let store = makeStore()
        await #expect(throws: GoogleAPIError.unauthenticated) { try await store.accessToken(for: "42", forceRefresh: false) }
        #expect(store.needsSignIn == ["42"])
        _ = try await store.accessToken(for: "43", forceRefresh: false)
    }

    @Test func activeAccountRestoredFromDefaults() throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        try seed("43", email: "c@d.co", refresh: "R2")
        defaults.set("43", forKey: "activeAccountID")
        #expect(makeStore().activeAccountID == "43")
    }

    @Test func staleActiveFallsBackToFirst() throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        try seed("43", email: "c@d.co", refresh: "R2")
        defaults.set("99", forKey: "activeAccountID")
        #expect(makeStore().activeAccountID == "42")
    }

    @Test func removeDeletesAndRevokes() async throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        let store = makeStore()
        await store.remove("42")
        #expect(try secure.loadAll().isEmpty)
        #expect(await endpoint.revoked == ["R1"])
    }

    @Test func reportUnauthenticatedMarksOnlyThatAccount() async throws {
        try seed("42", email: "a@b.co", refresh: "R1")
        try seed("43", email: "c@d.co", refresh: "R2")
        let store = makeStore()
        await store.tokenProvider(for: "42").reportUnauthenticated()
        #expect(store.needsSignIn == ["42"])
        store.markNeedsSignIn("99")
        #expect(store.needsSignIn == ["42"])
    }

    @Test func cancelledSignInLeavesStateUnchanged() async {
        auth.error = .cancelled
        let store = makeStore()
        await #expect(throws: AuthError.cancelled) { try await store.addAccount() }
        #expect(store.accounts.isEmpty)
    }

    @Test func keychainErrorAtLaunchKeepsTheRememberedActiveAccount() throws {
        // Background launch before first unlock: the Keychain can't be read yet.
        try seed("1", email: "a@b.co", refresh: "R1")
        try seed("2", email: "z@b.co", refresh: "R2")
        defaults.set("2", forKey: "activeAccountID")
        secure.failLoads(with: URLError(.userAuthenticationRequired))
        let store = makeStore()
        #expect(store.activeAccountID == "2")

        secure.failLoads(with: nil)
        store.reloadFromStore()
        #expect(store.accounts.map(\.id) == ["1", "2"])
        #expect(store.activeAccountID == "2")
    }

    @Test func keychainErrorOnReloadKeepsLoadedAccounts() throws {
        try seed("1", email: "a@b.co", refresh: "R1")
        try seed("2", email: "z@b.co", refresh: "R2")
        let store = makeStore()
        store.setActive("2")
        secure.failLoads(with: URLError(.userAuthenticationRequired))
        store.reloadFromStore()
        #expect(store.accounts.map(\.id) == ["1", "2"])
        #expect(store.activeAccountID == "2")
    }

    @Test func accountsArrivingLaterRestoreTheRememberedActiveAccount() throws {
        // iCloud Keychain hasn't synced yet: no accounts, no error.
        defaults.set("2", forKey: "activeAccountID")
        let store = makeStore()
        #expect(store.accounts.isEmpty)

        try seed("1", email: "a@b.co", refresh: "R1")
        try seed("2", email: "z@b.co", refresh: "R2")
        store.reloadFromStore()
        #expect(store.activeAccountID == "2")
    }
}
