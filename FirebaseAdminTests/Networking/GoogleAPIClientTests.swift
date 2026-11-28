import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct GoogleAPIClientTests {
    private let req = APIRequest(api: .crashlytics, url: URL(string: "https://x/y")!, targetProjectID: "p1")

    private func make(_ replies: [StubTransport.Reply] = [],
                      quota: [GoogleAPI: QuotaMode] = [:]) -> (GoogleAPIClient, StubTransport, FakeTokenProvider) {
        let transport = StubTransport(replies)
        let tokens = FakeTokenProvider()
        return (GoogleAPIClient(transport: transport, tokens: tokens, quotaModes: quota), transport, tokens)
    }

    private func reply(_ status: Int, _ fixture: String? = nil) -> StubTransport.Reply {
        .response(status: status, body: fixture.map(Fixture.data) ?? Data("{}".utf8))
    }

    @Test func fixturesLoadFromBundle() {
        #expect(!Fixture.data("error_service_disabled").isEmpty)
        #expect(!Fixture.data("error_permission_denied").isEmpty)
    }

    @Test func addsBearerAndNoQuotaHeaderByDefault() async throws {
        let (client, transport, _) = make()
        _ = try await client.data(req)
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer T1")
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-goog-user-project") == nil)
    }

    @Test func quotaOverrideSendsTargetProject() async throws {
        let (client, transport, _) = make(quota: [.crashlytics: .targetProject])
        _ = try await client.data(req)
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-goog-user-project") == "p1")
    }

    @Test func bodyAddsContentTypeAndMethod() async throws {
        let (client, transport, _) = make()
        _ = try await client.data(.init(api: .fcm, method: "POST", url: req.url, body: Data("{}".utf8)))
        #expect(transport.requests[0].value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(transport.requests[0].httpMethod == "POST")
        #expect(transport.requests[0].httpBody == Data("{}".utf8))
    }

    @Test func retriesOnceAfter401WithForcedRefresh() async throws {
        let (client, transport, tokens) = make([reply(401), reply(200)])
        _ = try await client.data(req)
        #expect(tokens.forcedRefreshes == 1)
        #expect(transport.requests.count == 2)
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer T2")
        #expect(tokens.unauthenticatedReports == 0)
    }

    @Test func second401IsUnauthenticated() async {
        let (client, transport, tokens) = make([reply(401), reply(401)])
        await #expect(throws: GoogleAPIError.unauthenticated) { try await client.data(req) }
        #expect(transport.requests.count == 2)
        #expect(tokens.unauthenticatedReports == 1)
    }

    @Test func serviceDisabledParsed() async {
        let (client, _, _) = make([reply(403, "error_service_disabled")])
        await #expect(throws: GoogleAPIError.serviceDisabled(
            service: "analyticsdata.googleapis.com",
            activationURL: URL(string: "https://console.developers.google.com/apis/api/analyticsdata.googleapis.com/overview?project=123"))) {
            try await client.data(req)
        }
    }

    @Test func permissionDeniedParsed() async {
        let (client, _, _) = make([reply(403, "error_permission_denied")])
        await #expect(throws: GoogleAPIError.permissionDenied("The caller does not have permission")) {
            try await client.data(req)
        }
    }

    @Test func missingScopeParsedBeforePermissionDenied() async {
        let body = Data(#"{"error":{"code":403,"message":"Request had insufficient authentication scopes.","status":"PERMISSION_DENIED","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}"#.utf8)
        let (client, _, _) = make([.response(status: 403, body: body)])
        await #expect(throws: GoogleAPIError.missingScope("Request had insufficient authentication scopes.")) {
            try await client.data(req)
        }
    }

    @Test func notFoundAndQuota() async {
        let notFound = Data(#"{"error":{"code":404,"message":"gone","status":"NOT_FOUND"}}"#.utf8)
        let (c1, _, _) = make([.response(status: 404, body: notFound)])
        await #expect(throws: GoogleAPIError.notFound("gone")) { try await c1.data(req) }

        let quota = Data(#"{"error":{"code":429,"message":"slow down","status":"RESOURCE_EXHAUSTED"}}"#.utf8)
        let (c2, _, _) = make([.response(status: 429, body: quota)])
        await #expect(throws: GoogleAPIError.quotaExceeded("slow down")) { try await c2.data(req) }
    }

    @Test func invalidArgumentAndServerErrors() async {
        let bad = Data(#"{"error":{"code":400,"message":"bad field","status":"INVALID_ARGUMENT"}}"#.utf8)
        let (c1, _, _) = make([.response(status: 400, body: bad)])
        await #expect(throws: GoogleAPIError.invalidArgument("bad field")) { try await c1.data(req) }

        let (c2, _, _) = make([.response(status: 503, body: Data("oops".utf8))])
        await #expect(throws: GoogleAPIError.server(status: 503, message: "oops")) { try await c2.data(req) }
    }

    @Test func offlineIsNetworkError() async {
        let error = URLError(.notConnectedToInternet)
        let (client, _, _) = make([.failure(error)])
        await #expect(throws: GoogleAPIError.network(error.localizedDescription)) { try await client.data(req) }
    }

    @Test func cancelledURLErrorIsCancellationError() async {
        let (client, _, _) = make([.failure(URLError(.cancelled))])
        await #expect(throws: CancellationError.self) { try await client.data(req) }
    }

    @Test func decodeMapsBadJSONToDecodingError() async throws {
        struct Thing: Decodable, Equatable { let name: String }
        let (ok, _, _) = make([.response(status: 200, body: Data(#"{"name":"a"}"#.utf8))])
        #expect(try await ok.decode(req, as: Thing.self) == Thing(name: "a"))

        let (bad, _, _) = make([.response(status: 200, body: Data("[]".utf8))])
        do {
            _ = try await bad.decode(req, as: Thing.self)
            Issue.record("expected decoding error")
        } catch let error as GoogleAPIError {
            guard case .decoding = error else { Issue.record("wrong error \(error)"); return }
        }
    }

    @Test func sendsCustomHeadersAndReadsETag() async throws {
        let (client, transport, _) = make([.response(status: 200, body: Data("{}".utf8), headers: ["ETag": "etag-1"])])
        let resp = try await client.response(.init(api: .remoteConfig, method: "PUT", url: req.url,
                                                   body: Data("{}".utf8), headers: ["If-Match": "etag-0"]))
        #expect(resp.etag == "etag-1")
        #expect(transport.requests[0].value(forHTTPHeaderField: "If-Match") == "etag-0")
    }

    @Test func missingETagIsNil() async throws {
        let (client, _, _) = make([reply(200)])
        #expect(try await client.response(req).etag == nil)
    }

    @Test func conflictStatusMapsToConflict() async {
        let body = Data(#"{"error":{"code":409,"message":"Version mismatch","status":"ABORTED"}}"#.utf8)
        let (client, _, _) = make([.response(status: 409, body: body)])
        await #expect(throws: GoogleAPIError.conflict("Version mismatch")) { try await client.data(req) }
    }
}
