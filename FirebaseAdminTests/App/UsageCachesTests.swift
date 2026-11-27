import Foundation
import Testing
@testable import FirebaseAdmin

private struct StubEndpoint: TokenEndpointing {
    func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse { throw AuthError.cancelled }
    func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse {
        TokenResponse(accessToken: "AT", expiresIn: 3600, refreshToken: nil, idToken: nil)
    }
    func revoke(token: String) async {}
}

private struct StubAuthenticator: WebAuthenticating {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL { throw AuthError.cancelled }
}

@MainActor @Suite struct UsageCachesTests {
    private func makeServices(_ replies: [StubTransport.Reply]) throws -> (AppServices, StubTransport) {
        let secure = InMemorySecureStore()
        try secure.save(StoredAccount(account: .init(id: "a1", email: "a@b.co", name: nil, pictureURL: nil), refreshToken: "R"))
        let suite = "UsageCachesTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AccountStore(store: secure, endpoint: StubEndpoint(), authenticator: StubAuthenticator(),
                                 config: OAuthConfig(clientID: "1-a.apps.googleusercontent.com"), defaults: defaults)
        let transport = StubTransport(replies)
        return (AppServices(accounts: store, transport: transport, defaults: defaults), transport)
    }

    private func billed() -> StubTransport.Reply { .response(status: 200, body: Fixture.data("billing_enabled")) }

    @Test func openingAProjectFillsTheBillingCache() async throws {
        let (services, transport) = try makeServices([billed()])
        await services.loadBilling(projectID: "p", accountID: "a1")
        #expect(services.billingByProject["p"] == .billed(accountID: "01AB23-CDEF45-678901"))
        // Already cached with a known status: no second lookup.
        await services.loadBilling(projectID: "p", accountID: "a1")
        #expect(transport.requests.filter { $0.url?.host() == "cloudbilling.googleapis.com" }.count == 1)
    }

    @Test func unknownIsRetriedAndACancelledLookupIsNotStored() async throws {
        let (services, _) = try makeServices([.response(status: 403, body: Data("{}".utf8)), billed()])
        await services.loadBilling(projectID: "p", accountID: "a1")
        #expect(services.billingByProject["p"] == .unknown)
        await services.loadBilling(projectID: "p", accountID: "a1")
        #expect(services.billingByProject["p"] == .billed(accountID: "01AB23-CDEF45-678901"))

        let (slow, _) = try makeServices([])
        let task = Task { await slow.loadBilling(projectID: "q", accountID: "a1") }
        task.cancel()
        await task.value
        #expect(slow.billingByProject["q"] == nil)
    }

    @Test func removingAnAccountClearsUsageCaches() async throws {
        let (services, _) = try makeServices([])
        services.billingByProject["p"] = .noBilling
        services.quotaBoard.update(propertyID: "1", projectName: "P",
                                   quota: PropertyQuota(tokensPerDay: .init(consumed: 1, remaining: 9), tokensPerHour: nil))
        await services.removeAccount("a1")
        #expect(services.billingByProject.isEmpty)
        #expect(services.quotaBoard.byProperty.isEmpty)
    }
}
