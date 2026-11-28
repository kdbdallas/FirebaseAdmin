import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct BreakdownServiceTests {
    private let event = DrillSubject(kind: .event, name: "screen_view", total: 100)
    private let version = DrillSubject(kind: .appVersion, name: "4.2.0", total: 10)

    private func body(_ request: RunReportRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.encoded()) as? [String: Any])
    }

    private func names(_ value: Any?) -> [String] {
        (value as? [[String: String]] ?? []).compactMap { $0["name"] }
    }

    private func rows(_ values: [[String]], _ dimension: BreakdownDimension) throws -> [BreakdownRow] {
        let json: [String: Any] = ["rows": values.map {
            ["dimensionValues": $0.map { ["value": $0] }, "metricValues": [["value": "5"]]]
        }]
        let response = try RunReportResponse.decode(JSONSerialization.data(withJSONObject: json))
        return AnalyticsService.breakdownRows(from: response, dimension: dimension)
    }

    @Test func optionsPerSubject() {
        let a = CustomDimension(apiName: "customEvent:a", label: "A")
        let other = CustomDimension(apiName: "customEvent:b[other]", label: "B")
        func options(_ kind: DrillKind) -> [BreakdownDimension] {
            BreakdownDimension.options(for: DrillSubject(kind: kind, name: "x", total: 0), custom: [a, other])
        }
        #expect(options(.event) == [.screens, .versions, .platforms, .countries, .custom(a)])
        #expect(options(.appVersion) == [.events, .screens, .platforms, .countries])
        #expect(options(.platform) == [.events, .screens, .versions, .countries])
        #expect(options(.country) == [.events, .screens, .versions, .platforms])
    }

    @Test func eventScreensRequest() throws {
        let json = try body(AnalyticsService.breakdownRequest(event, by: .screens, range: .last28, streamID: "s1"))
        #expect(names(json["dimensions"]) == ["unifiedScreenName", "unifiedScreenClass"])
        #expect(names(json["metrics"]) == ["eventCount"])
        #expect(json["limit"] as? String == "25")
        let group = (json["dimensionFilter"] as? [String: Any])?["andGroup"] as? [String: Any]
        let filters = (group?["expressions"] as? [[String: Any]])?.compactMap { $0["filter"] as? [String: Any] } ?? []
        #expect(filters.map { $0["fieldName"] as? String } == ["eventName", "streamId"])
        #expect(filters.map { ($0["stringFilter"] as? [String: Any])?["value"] as? String } == ["screen_view", "s1"])
        // GA4 matches without regard to case unless told otherwise, mixing `Login` into `login`.
        #expect(filters.map { ($0["stringFilter"] as? [String: Any])?["caseSensitive"] as? Bool } == [true, true])
    }

    @Test func withoutStreamUsesSingleFilter() throws {
        let subject = DrillSubject(kind: .platform, name: "iOS", total: 1)
        let json = try body(AnalyticsService.breakdownRequest(subject, by: .events, range: .last7, streamID: nil))
        let filter = json["dimensionFilter"] as? [String: Any]
        #expect((filter?["filter"] as? [String: Any])?["fieldName"] as? String == "platform")
        #expect(filter?["andGroup"] == nil)
    }

    @Test(arguments: [(DrillKind.appVersion, BreakdownDimension.events, "eventCount"),
                      (.appVersion, .screens, "screenPageViews"),
                      (.appVersion, .countries, "activeUsers"),
                      (.event, .versions, "eventCount")])
    func metricPerBreakdown(kind: DrillKind, dimension: BreakdownDimension, metric: String) throws {
        let request = AnalyticsService.breakdownRequest(DrillSubject(kind: kind, name: "x", total: 0),
                                                        by: dimension, range: .last7, streamID: nil)
        let json = try body(request)
        #expect(names(json["metrics"]) == [metric])
        #expect(dimension.metric(for: kind).name == metric)
    }

    @Test func screenTitleFallback() throws {
        let result = try rows([["Home", "HomeView"], ["(not set)", "SettingsView"], ["", "(not set)"], ["Cart", ""]], .screens)
        #expect(result.map(\.title) == ["Home", "SettingsView", "(not set)", "Cart"])
        #expect(result.map(\.subtitle) == ["HomeView", nil, nil, nil])
        #expect(Set(result.map(\.id)).count == 4)
    }

    @Test func customRowsDropNotSet() throws {
        let custom = BreakdownDimension.custom(CustomDimension(apiName: "customEvent:item", label: "Item"))
        #expect(try rows([["(not set)"], [""], ["hat"]], custom).map(\.title) == ["hat"])
        #expect(try rows([[""]], .countries).map(\.title) == ["(not set)"])
    }

    @Test func parsesCustomDimensions() throws {
        let data = Data(#"""
        {"dimensions":[{"apiName":"eventName","uiName":"Event name"},
          {"apiName":"customEvent:item_name","uiName":"Item name"},
          {"apiName":"customEvent:level[level_up]"},
          {"apiName":"customUser:plan","uiName":"Plan"}]}
        """#.utf8)
        let result = try AnalyticsService.parseCustomDimensions(data)
        #expect(result.map(\.apiName) == ["customEvent:item_name", "customEvent:level[level_up]"])
        #expect(result.map(\.label) == ["Item name", "level"])
        #expect(result[0].applies(to: "anything"))
        #expect(result[1].applies(to: "level_up"))
        #expect(!result[1].applies(to: "screen_view"))
    }

    @Test func metadataURL() async throws {
        let transport = StubTransport()
        let service = AnalyticsService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
        #expect(try await service.customDimensions(propertyID: "123", projectID: "p").isEmpty)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.absoluteString == "https://analyticsdata.googleapis.com/v1beta/properties/123/metadata")
    }

    @Test func breakdownPermissionDeniedNamesProperty() async {
        let transport = StubTransport([.response(status: 403, body: Data(
            #"{"error":{"code":403,"message":"no","status":"PERMISSION_DENIED"}}"#.utf8))])
        let service = AnalyticsService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
        await #expect(throws: GoogleAPIError.analyticsPropertyAccess(propertyID: "123", message: "no")) {
            try await service.breakdown(version, by: .events, propertyID: "123", range: .last7, streamID: nil, projectID: nil)
        }
    }
}
