import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct RemoteConfigServiceTests {
    private func make(_ replies: [StubTransport.Reply]) -> (RemoteConfigService, StubTransport) {
        let transport = StubTransport(replies)
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        return (RemoteConfigService(client: client), transport)
    }

    private func error(_ status: Int, _ code: String, _ message: String) -> StubTransport.Reply {
        .response(status: status, body: Data(#"{"error":{"code":\#(status),"message":"\#(message)","status":"\#(code)"}}"#.utf8))
    }

    private func etagged(_ etag: String) -> StubTransport.Reply {
        .response(status: 200, body: Data(#"{"parameters":{}}"#.utf8), headers: ["ETag": etag])
    }

    private let body = JSONValue.object(["parameters": .object([:])])

    @Test func fetchReadsETagAndSendsGzip() async throws {
        let (service, transport) = make([.response(status: 200, body: Fixture.data("remote_config_template"), headers: ["ETag": "\"e1\""])])
        let template = try await service.template(projectID: "p1")
        #expect(template.etag == "\"e1\"")
        #expect(!template.parameters.isEmpty)
        let request = try #require(transport.requests.first)
        #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "gzip")
        #expect(request.url == RemoteConfigService.url(projectID: "p1"))
        #expect(request.url?.absoluteString == "https://firebaseremoteconfig.googleapis.com/v1/projects/p1/remoteConfig")
    }

    @Test func notFoundIsEmptyTemplate() async throws {
        let (service, _) = make([error(404, "NOT_FOUND", "no template")])
        let template = try await service.template(projectID: "p1")
        #expect(template == .empty)
    }

    @Test func publishSendsIfMatchAndBody() async throws {
        let (service, transport) = make([etagged("\"e2\"")])
        let result = try await service.publish(body, etag: "e1", projectID: "p1")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.value(forHTTPHeaderField: "If-Match") == "e1")
        #expect(request.value(forHTTPHeaderField: "Accept-Encoding") == "gzip")
        #expect(request.url?.query == nil)
        #expect(try JSONValue.parse(try #require(request.httpBody)) == body)
        #expect(result.etag == "\"e2\"")
    }

    @Test func validateUsesQueryParameter() async throws {
        let (service, transport) = make([etagged("\"e1\"")])
        try await service.validate(body, etag: "e1", projectID: "p1")
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PUT")
        #expect(request.url?.absoluteString.hasSuffix("?validateOnly=true") == true)
        #expect(request.value(forHTTPHeaderField: "If-Match") == "e1")
    }

    @Test func conflict409PassesThrough() async {
        let (service, transport) = make([error(409, "ABORTED", "Version mismatch")])
        await #expect(throws: GoogleAPIError.conflict("Version mismatch")) {
            _ = try await service.publish(body, etag: "e1", projectID: "p1")
        }
        #expect(transport.requests.count == 1)
    }

    @Test func badRequestWithChangedETagIsConflict() async {
        let (service, transport) = make([error(400, "INVALID_ARGUMENT", "Version mismatch"), etagged("e9")])
        await #expect(throws: GoogleAPIError.conflict("Version mismatch")) {
            _ = try await service.publish(body, etag: "e1", projectID: "p1")
        }
        #expect(transport.requests.last?.httpMethod == "GET")
        #expect(transport.requests.last?.value(forHTTPHeaderField: "Accept-Encoding") == "gzip")
    }

    @Test func badRequestWithSameETagIsValidationError() async {
        let (service, _) = make([error(400, "INVALID_ARGUMENT", "Bad JSON"), etagged("e1")])
        await #expect(throws: GoogleAPIError.invalidArgument("Bad JSON")) {
            try await service.validate(body, etag: "e1", projectID: "p1")
        }
    }

    @Test func failedConflictCheckRethrowsOriginal() async {
        let (service, _) = make([error(400, "INVALID_ARGUMENT", "Bad JSON"), .failure(URLError(.notConnectedToInternet))])
        await #expect(throws: GoogleAPIError.invalidArgument("Bad JSON")) {
            _ = try await service.publish(body, etag: "e1", projectID: "p1")
        }
    }
}
