import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct BigQueryServiceTests {
    private let base = "https://bigquery.googleapis.com/bigquery/v2/projects/p"

    private func service(_ replies: [StubTransport.Reply], quotaModes: [GoogleAPI: QuotaMode] = [:]) -> (BigQueryService, StubTransport) {
        let transport = StubTransport(replies)
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider(), quotaModes: quotaModes)
        return (BigQueryService(client: client), transport)
    }

    private func body(_ request: URLRequest?) throws -> [String: Any] {
        let data = try #require(request?.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func missingDatasetIsNil() async throws {
        let (svc, transport) = service([.response(status: 404, body: Fixture.data("bq_dataset_not_found"))])
        #expect(try await svc.performanceTables(projectID: "p") == nil)
        #expect(transport.requests.first?.url?.absoluteString == "\(base)/datasets/firebase_performance/tables")
        #expect(transport.requests.first?.httpMethod == "GET")
    }

    @Test func listsTableNames() async throws {
        let (svc, _) = service([.response(status: 200, body: Fixture.data("bq_tables"))])
        #expect(try await svc.performanceTables(projectID: "p") == ["com_example_app_ANDROID", "com_example_app_IOS"])
    }

    @Test func emptyDatasetIsAnEmptyList() async throws {
        let (svc, _) = service([.response(status: 200, body: Data(#"{"kind":"bigquery#tableList","etag":"x","totalItems":0}"#.utf8))])
        #expect(try await svc.performanceTables(projectID: "p") == [])
    }

    @Test func followsTablePages() async throws {
        let page1 = Data(#"{"tables":[{"tableReference":{"projectId":"p","datasetId":"firebase_performance","tableId":"a_IOS"}}],"nextPageToken":"tok 2"}"#.utf8)
        let page2 = Data(#"{"tables":[{"tableReference":{"projectId":"p","datasetId":"firebase_performance","tableId":"b_IOS"}}]}"#.utf8)
        let (svc, transport) = service([.response(status: 200, body: page1), .response(status: 200, body: page2)])
        #expect(try await svc.performanceTables(projectID: "p") == ["a_IOS", "b_IOS"])
        let second = try #require(transport.requests.last?.url)
        #expect(URLComponents(url: second, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "pageToken" }?.value == "tok 2")
    }

    @Test func otherErrorsStillThrow() async throws {
        let (svc, _) = service([.response(status: 403, body: Fixture.data("error_permission_denied"))])
        await #expect(throws: GoogleAPIError.self) { try await svc.performanceTables(projectID: "p") }
    }

    @Test func ingestionTimePartitioning() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_table_meta"))])
        #expect(try await svc.partitionColumn(projectID: "p", table: "com_example_app_IOS") == "_PARTITIONTIME")
        #expect(transport.requests.first?.url?.absoluteString == "\(base)/datasets/firebase_performance/tables/com_example_app_IOS")
    }

    @Test func columnPartitioning() async throws {
        let (svc, _) = service([.response(status: 200, body: Data(#"{"timePartitioning":{"type":"DAY","field":"event_timestamp"}}"#.utf8))])
        #expect(try await svc.partitionColumn(projectID: "p", table: "t") == "event_timestamp")
    }

    @Test func dryRunBodyAndParse() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_dryrun"))])
        let bytes = try await svc.dryRun(projectID: "p", sql: "SELECT 1")
        #expect(bytes == 123456)
        let request = transport.requests.first
        #expect(request?.httpMethod == "POST")
        #expect(request?.url?.absoluteString == "\(base)/queries")
        let body = try body(request)
        #expect(body["dryRun"] as? Bool == true)
        #expect(body["query"] as? String == "SELECT 1")
        #expect(body["useLegacySql"] as? Bool == false)
        #expect(body["timeoutMs"] as? Int == 20000)
        #expect(body["maximumBytesBilled"] == nil)
    }

    @Test func runSendsMaximumBytesBilledAsString() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_query_complete"))])
        let result = try await svc.run(projectID: "p", sql: "SELECT 1", maxBytesBilled: 10_000_000_000, estimatedBytesBilled: 999)
        let body = try body(transport.requests.first)
        #expect(body["maximumBytesBilled"] as? String == "10000000000")
        #expect(body["dryRun"] == nil)
        #expect(body["useLegacySql"] as? Bool == false)
        #expect(body["timeoutMs"] as? Int == 20000)
        #expect(result.bytesBilled == 10_485_760) // totalBytesBilled wins over the estimate
        #expect(result.rows == [["2026-11-25", "412", "812000", "1730000"], ["2026-11-26", "388", "790000", nil]])
        #expect(transport.requests.count == 1)
    }

    @Test func runPollsUntilComplete() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_query_pending")),
                                        .response(status: 200, body: Fixture.data("bq_query_pending")),
                                        .response(status: 200, body: Fixture.data("bq_get_results"))])
        let result = try await svc.run(projectID: "p", sql: "SELECT 1", maxBytesBilled: 10_000_000_000, estimatedBytesBilled: 10_485_760)
        #expect(transport.requests.count == 3)
        #expect(transport.requests[1].httpMethod == "GET")
        let poll = try #require(transport.requests[1].url)
        let components = try #require(URLComponents(url: poll, resolvingAgainstBaseURL: false))
        #expect(components.path == "/bigquery/v2/projects/p/queries/job_pending_0001")
        #expect(components.queryItems?.first { $0.name == "location" }?.value == "US")
        #expect(components.queryItems?.first { $0.name == "timeoutMs" }?.value == "20000")
        #expect(result.rows.count > 0)
        #expect(result.rows[0][0] == "api.example.com/v1/items/**")
        // getQueryResults has no totalBytesBilled, so the loader's estimate is used.
        #expect(result.bytesBilled == 10_485_760)
    }

    @Test func runGivesUpAfterFivePolls() async throws {
        let pending = Fixture.data("bq_query_pending")
        let (svc, transport) = service(Array(repeating: .response(status: 200, body: pending), count: 7))
        await #expect(throws: BigQueryService.QueryStillRunning.self) {
            try await svc.run(projectID: "p", sql: "SELECT 1", maxBytesBilled: 1, estimatedBytesBilled: 1)
        }
        #expect(transport.requests.count == 6) // the query plus five polls
    }

    @Test func failedJobThrows() async throws {
        let error = Data(#"{"error":{"code":400,"message":"Query exceeded limit for bytes billed: 10000000000.","status":"INVALID_ARGUMENT"}}"#.utf8)
        let (svc, _) = service([.response(status: 400, body: error)])
        await #expect(throws: GoogleAPIError.invalidArgument("Query exceeded limit for bytes billed: 10000000000.")) {
            try await svc.run(projectID: "p", sql: "SELECT 1", maxBytesBilled: 1, estimatedBytesBilled: 1)
        }
    }

    @Test func everyRequestTargetsTheProject() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_tables")),
                                        .response(status: 200, body: Fixture.data("bq_table_meta")),
                                        .response(status: 200, body: Fixture.data("bq_dryrun")),
                                        .response(status: 200, body: Fixture.data("bq_query_pending")),
                                        .response(status: 200, body: Fixture.data("bq_get_results"))],
                                       quotaModes: [.bigQuery: .targetProject])
        _ = try await svc.performanceTables(projectID: "p")
        _ = try await svc.partitionColumn(projectID: "p", table: "t")
        _ = try await svc.dryRun(projectID: "p", sql: "SELECT 1")
        _ = try await svc.run(projectID: "p", sql: "SELECT 1", maxBytesBilled: 1, estimatedBytesBilled: 1)
        #expect(transport.requests.count == 5)
        for request in transport.requests {
            #expect(request.value(forHTTPHeaderField: "x-goog-user-project") == "p")
        }
    }

    @Test func defaultQuotaModeSendsNoUserProject() async throws {
        let (svc, transport) = service([.response(status: 200, body: Fixture.data("bq_dryrun"))])
        _ = try await svc.dryRun(projectID: "p", sql: "SELECT 1")
        #expect(transport.requests.first?.value(forHTTPHeaderField: "x-goog-user-project") == nil)
    }
}
