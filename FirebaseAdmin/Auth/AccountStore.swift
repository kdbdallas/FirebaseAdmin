import Foundation
import Observation
import OSLog

protocol AccessTokenProviding: Sendable {
    func accessToken(forceRefresh: Bool) async throws -> String
    /// Called by the API client when a request is still unauthorized after a token refresh.
    func reportUnauthenticated() async
}

@MainActor @Observable
final class AccountStore {
    private(set) var accounts: [GoogleAccount] = []
    private(set) var activeAccountID: String?
    private(set) var needsSignIn: Set<String> = []

    var activeAccount: GoogleAccount? { accounts.first { $0.id == activeAccountID } }

    @ObservationIgnored private let store: any SecureStore
    @ObservationIgnored private let endpoint: any TokenEndpointing
    @ObservationIgnored private let authenticator: any WebAuthenticating
    @ObservationIgnored private let config: OAuthConfig?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: @Sendable () -> Date

    @ObservationIgnored private var refreshTokens: [String: String] = [:]
    @ObservationIgnored private var cache: [String: (token: String, expiry: Date)] = [:]
    @ObservationIgnored private var inFlight: [String: Task<String, Error>] = [:]

    private static let activeKey = "activeAccountID"
    private static let logger = Logger(subsystem: "FirebaseAdmin", category: "Accounts")

    init(store: any SecureStore, endpoint: any TokenEndpointing, authenticator: any WebAuthenticating,
         config: OAuthConfig?, defaults: UserDefaults, now: @escaping @Sendable () -> Date = Date.init) {
        self.store = store
        self.endpoint = endpoint
        self.authenticator = authenticator
        self.config = config
        self.defaults = defaults
        self.now = now
        activeAccountID = defaults.string(forKey: Self.activeKey)
        reloadFromStore()
    }

    /// Reads the accounts from the Keychain. A read error (e.g. a background launch before the
    /// first unlock) keeps the current state instead of looking like "no accounts".
    func reloadFromStore() {
        let stored: [StoredAccount]
        do {
            stored = try store.loadAll()
        } catch {
            Self.logger.error("Loading accounts from the Keychain failed: \(String(describing: error), privacy: .public)")
            return
        }
        refreshTokens = Dictionary(stored.map { ($0.account.id, $0.refreshToken) }, uniquingKeysWith: { _, b in b })
        accounts = stored.map(\.account).sorted { $0.email.localizedCaseInsensitiveCompare($1.email) == .orderedAscending }
        needsSignIn.formIntersection(accounts.map(\.id))
        if activeAccountID == nil || !accounts.contains(where: { $0.id == activeAccountID }) {
            let remembered = defaults.string(forKey: Self.activeKey)
            activeAccountID = accounts.contains { $0.id == remembered } ? remembered : accounts.first?.id
        }
    }

    func setActive(_ id: String) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        activeAccountID = id
        defaults.set(id, forKey: Self.activeKey)
    }

    @discardableResult
    func addAccount() async throws -> GoogleAccount {
        let account = try await signIn(expecting: nil)
        setActive(account.id)
        return account
    }

    func reauthenticate(_ id: String) async throws {
        _ = try await signIn(expecting: id)
    }

    func remove(_ id: String) async {
        let token = refreshTokens[id]
        try? store.delete(id: id)
        cache[id] = nil
        inFlight[id]?.cancel()
        inFlight[id] = nil
        needsSignIn.remove(id)
        reloadFromStore()
        if let current = activeAccountID { defaults.set(current, forKey: Self.activeKey) }
        else { defaults.removeObject(forKey: Self.activeKey) }
        if let token { await endpoint.revoke(token: token) }
    }

    func accessToken(for id: String, forceRefresh: Bool) async throws -> String {
        if !forceRefresh, let c = cache[id], c.expiry > now() { return c.token }
        if let task = inFlight[id] { return try await task.value }
        guard let config, let refreshToken = refreshTokens[id] else { throw GoogleAPIError.unauthenticated }
        let endpoint = self.endpoint
        let task = Task { @MainActor () -> String in
            defer { self.inFlight[id] = nil }
            do {
                let response = try await endpoint.refresh(refreshToken: refreshToken, config: config)
                self.cache[id] = (response.accessToken, self.now().addingTimeInterval(TimeInterval(response.expiresIn - 60)))
                self.needsSignIn.remove(id)
                return response.accessToken
            } catch AuthError.invalidGrant {
                self.cache[id] = nil
                self.needsSignIn.insert(id)
                throw GoogleAPIError.unauthenticated
            }
        }
        inFlight[id] = task
        return try await task.value
    }

    func markNeedsSignIn(_ id: String) {
        guard accounts.contains(where: { $0.id == id }) else { return }
        needsSignIn.insert(id)
    }

    func tokenProvider(for id: String) -> any AccessTokenProviding {
        StoreTokenProvider(store: self, id: id)
    }

    // MARK: - Private

    private func signIn(expecting expectedID: String?) async throws -> GoogleAccount {
        guard let config else { throw AuthError.missingClientID }
        let request = AuthorizationRequest.make(config: config)
        let callback = try await authenticator.authenticate(url: request.url, callbackScheme: config.redirectScheme)
        let code = try request.authorizationCode(from: callback)
        let response = try await endpoint.exchange(code: code, verifier: request.pkce.verifier, config: config)
        guard let idToken = response.idToken else { throw AuthError.invalidIDToken }
        let claims = try IDTokenClaims(jwt: idToken)
        if let expectedID, claims.sub != expectedID { throw AuthError.invalidIDToken }
        guard let refresh = response.refreshToken ?? refreshTokens[claims.sub] else { throw AuthError.invalidGrant }

        let account = GoogleAccount(id: claims.sub, email: claims.email, name: claims.name, pictureURL: claims.picture)
        try store.save(StoredAccount(account: account, refreshToken: refresh))
        cache[account.id] = (response.accessToken, now().addingTimeInterval(TimeInterval(response.expiresIn - 60)))
        needsSignIn.remove(account.id)
        reloadFromStore()
        return account
    }
}

private struct StoreTokenProvider: AccessTokenProviding {
    let store: AccountStore
    let id: String
    func accessToken(forceRefresh: Bool) async throws -> String {
        try await store.accessToken(for: id, forceRefresh: forceRefresh)
    }
    func reportUnauthenticated() async {
        await store.markNeedsSignIn(id)
    }
}
