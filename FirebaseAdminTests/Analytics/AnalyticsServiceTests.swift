import Foundation
import Testing
@testable import FirebaseAdmin

/// Answers each runReport call with the fixture for its first dimension (KPIs have none).
private final class ReportTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let fixtures: [String: String] = ["": "ga_kpis", "date": "ga_daily", "eventName": "ga_events"]

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
        let dimension = ((body["dimensions"] as? [[String: String]])?.first?["name"]) ?? ""
        let data = fixtures[dimension].map(Fixture.data) ?? Data("{}".utf8)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct AnalyticsServiceTests {
    private func service(_ transport: any HTTPTransport) -> AnalyticsService {
        AnalyticsService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
    }

    private static func denied(_ json: String) -> StubTransport {
        StubTransport(Array(repeating: .response(status: 403, body: Data(json.utf8)), count: 6))
    }

    @Test func propertyPermissionDeniedNamesTheProperty() async {
        let s = service(Self.denied(#"{"error":{"code":403,"message":"User does not have sufficient permissions for this property.","status":"PERMISSION_DENIED"}}"#))
        await #expect(throws: GoogleAPIError.analyticsPropertyAccess(
            propertyID: "123", message: "User does not have sufficient permissions for this property.")) {
            try await s.overview(propertyID: "123", range: .last28, streamID: nil)
        }
    }

    @Test func missingScopeIsNotReportedAsPropertyAccess() async {
        let s = service(Self.denied(#"{"error":{"code":403,"message":"Request had insufficient authentication scopes.","status":"PERMISSION_DENIED","details":[{"reason":"ACCESS_TOKEN_SCOPE_INSUFFICIENT"}]}}"#))
        await #expect(throws: GoogleAPIError.missingScope("Request had insufficient authentication scopes.")) {
            try await s.overview(propertyID: "123", range: .last28, streamID: nil)
        }
    }

    @Test func kpiRequestBody() throws {
        let body = try JSONSerialization.jsonObject(with: AnalyticsService.kpiRequest(range: .last28, streamID: "s1").encoded()) as! [String: Any]
        let ranges = body["dateRanges"] as! [[String: String]]
        #expect(ranges == [["startDate": "28daysAgo", "endDate": "yesterday"], ["startDate": "56daysAgo", "endDate": "29daysAgo"]])
        #expect((body["metrics"] as! [[String: String]]).map { $0["name"]! } == ["activeUsers", "newUsers", "sessions", "userEngagementDuration", "eventCount"])
        #expect(body["returnPropertyQuota"] as? Bool == true)
        #expect(((body["dimensionFilter"] as! [String: Any])["filter"] as! [String: Any])["fieldName"] as? String == "streamId")
    }

    @Test func requestWithoutStreamOmitsFilter() throws {
        let body = try JSONSerialization.jsonObject(with: AnalyticsService.eventsRequest(range: .last7, streamID: nil).encoded()) as! [String: Any]
        #expect(body["dimensionFilter"] == nil)
        #expect(body["limit"] as? String == "10")
        #expect(body["dimensions"] as? [[String: String]] == [["name": "eventName"]])
    }

    @Test func parseKPIsSplitsDateRanges() throws {
        let k = try AnalyticsService.parseKPIs(Fixture.data("ga_kpis"))
        #expect(k.first { $0.id == "activeUsers" }?.change == 1.0)
        #expect(k.first { $0.id == "avgEngagement" }?.value == 30)
        #expect(k.first { $0.id == "avgEngagement" }?.previous == 25)
        #expect(k.map(\.id) == ["activeUsers", "newUsers", "sessions", "avgEngagement", "eventCount"])
        #expect(k.first { $0.id == "eventCount" }?.change == 0)
    }

    @Test func parseKPIsWithoutRowsIsEmptyNotAnError() throws {
        let k = try AnalyticsService.parseKPIs(Data("{}".utf8))
        #expect(k.count == 5)
        #expect(k.allSatisfy { $0.value == 0 && $0.previous == nil })
    }

    @Test func parseDailyReadsUTCDates() throws {
        let points = try AnalyticsService.parseDaily(Fixture.data("ga_daily"))
        #expect(points.map(\.value) == [31, 42, 27])
        #expect(points[0].date == Date(timeIntervalSince1970: 1_795_478_400)) // 2026-11-24T00:00:00Z
    }

    @Test func parseCountsKeepsOrder() throws {
        let counts = try AnalyticsService.parseCounts(Fixture.data("ga_events"))
        #expect(counts == [NamedCount(name: "screen_view", count: 2400), NamedCount(name: "session_start", count: 450),
                           NamedCount(name: "first_open", count: 80)])
    }

    @Test func kpiChangeNilWhenPreviousZero() { #expect(KPI(id: "x", title: "x", value: 5, previous: 0).change == nil) }

    @Test func quotaLowThreshold() {
        #expect(PropertyQuota(tokensPerDay: .init(consumed: 170_000, remaining: 30_000), tokensPerHour: nil).isLow)   // 15% left
        #expect(!PropertyQuota(tokensPerDay: .init(consumed: 100_000, remaining: 100_000), tokensPerHour: nil).isLow)
    }

    @Test func bindingWindowRoundsDownAndNilWithoutBudgets() {
        #expect(PropertyQuota(tokensPerDay: .init(consumed: 1, remaining: 2), tokensPerHour: nil).binding?.percent == 66)
        #expect(PropertyQuota(tokensPerDay: nil, tokensPerHour: nil).binding == nil)
        #expect(PropertyQuota(tokensPerDay: nil, tokensPerHour: nil).warningMessage == nil)
        #expect(PropertyQuota(tokensPerDay: .init(consumed: 100, remaining: 100), tokensPerHour: nil).warningMessage == nil)
    }

    @Test func warningNamesHourWhenHourlyIsBinding() {
        let q = PropertyQuota(tokensPerDay: .init(consumed: 10, remaining: 90), tokensPerHour: .init(consumed: 90, remaining: 10))
        #expect(q.warningMessage == "Analytics quota for this property is running low: 10% of this hour's tokens left.")
    }

    @Test func warningNamesTodayWhenDailyIsBinding() {
        let q = PropertyQuota(tokensPerDay: .init(consumed: 85, remaining: 15), tokensPerHour: .init(consumed: 20, remaining: 80))
        #expect(q.warningMessage == "Analytics quota for this property is running low: 15% of today's tokens left.")
    }

    @Test func warningNamesHourWhenOnlyHourlyPresent() {
        let q = PropertyQuota(tokensPerDay: nil, tokensPerHour: .init(consumed: 85, remaining: 15))
        #expect(q.warningMessage == "Analytics quota for this property is running low: 15% of this hour's tokens left.")
    }

    @Test func overviewIssuesSixRequestsToRunReport() async throws {
        let transport = ReportTransport()
        let overview = try await service(transport).overview(propertyID: "123", range: .last28, streamID: "s1")
        #expect(transport.requests.count == 6)
        #expect(transport.requests.allSatisfy { $0.url!.absoluteString == "https://analyticsdata.googleapis.com/v1beta/properties/123:runReport" })
        #expect(transport.requests.allSatisfy { $0.httpMethod == "POST" })
        #expect(overview.kpis.first { $0.id == "activeUsers" }?.value == 200)
        #expect(overview.dailyActiveUsers.count == 3)
        #expect(overview.topEvents.first?.name == "screen_view")
        #expect(overview.platforms.isEmpty)
        // The events response has the lowest remaining quota (15% of today's tokens).
        #expect(overview.quota?.tokensPerDay == .init(consumed: 170_000, remaining: 30_000))
        #expect(overview.quota?.isLow == true)
    }

    @Test func overviewWithNoRowsIsEmpty() async throws {
        let overview = try await service(StubTransport()).overview(propertyID: "9", range: .last7, streamID: nil)
        #expect(overview.dailyActiveUsers.isEmpty && overview.topEvents.isEmpty && overview.countries.isEmpty)
        #expect(overview.quota == nil)
    }

    @Test func overviewFailsWhenAnyReportFails() async {
        let transport = StubTransport([.response(status: 403, body: Fixture.data("error_permission_denied"))])
        await #expect(throws: GoogleAPIError.self) {
            _ = try await service(transport).overview(propertyID: "1", range: .last7, streamID: nil)
        }
    }
}
