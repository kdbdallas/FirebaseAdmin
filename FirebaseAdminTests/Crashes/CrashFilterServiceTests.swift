import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct CrashFilterServiceTests {
    private let now = ISO8601DateFormatter().date(from: "2026-11-27T12:00:00Z")!
    private let ios = ProjectApp(id: "1:123:ios:abc", displayName: "App", identifier: "com.example.Demo", platform: .ios)

    private func value(_ label: String, _ api: [String]? = nil) -> CrashFilterValue {
        CrashFilterValue(label: label, apiValues: api ?? [label])
    }

    private func items(_ url: URL, _ name: String) -> [String] {
        (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { $0.name == name }.compactMap(\.value)
    }

    private func service(_ transport: StubTransport) -> CrashlyticsService {
        CrashlyticsService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
    }

    @Test func filtersBecomeRepeatedQueryItems() {
        var filters = CrashFilters()
        filters[.devices] = value("iPad mini", ["Apple (iPad16,1)", "Apple (iPad16,2)"])
        filters[.versions] = value("1.0 (42)")
        let url = CrashlyticsService.reportURL(projectNumber: "123", appID: "a", report: .topIssues, range: .last7,
                                               now: now, filters: filters)
        #expect(items(url, "filter.device.display_names") == ["Apple (iPad16,1)", "Apple (iPad16,2)"])
        #expect(items(url, "filter.version.display_names") == ["1.0 (42)"])
        #expect(items(url, "filter.operating_system.display_names") == [])
        #expect(items(url, "filter.interval.start_time") == ["2026-11-20T12:05:00Z"])
        #expect(items(url, "page_size") == ["25"])
    }

    @Test func filterValuesArePercentEncoded() throws {
        var filters = CrashFilters()
        filters[.versions] = value("2.0+beta & #1 100% (7)")
        let url = CrashlyticsService.eventsURL(projectNumber: "123", appID: "a", issueID: "i", range: .last7,
                                               now: now, filters: filters)
        #expect(items(url, "filter.version.display_names") == ["2.0+beta & #1 100% (7)"])
        #expect(items(url, "filter.issue.id") == ["i"])
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        #expect(!query.contains("+") && !query.contains("#") && !query.contains(" "))
    }

    @Test func parsesVersionAndOSOptions() throws {
        let versions = try CrashlyticsService.parseOptions(Fixture.data("live_crashlytics_topVersions"))
        #expect(versions == [CrashFilterOption(value: value("1.0 (42)"), count: 1)])
        let systems = try CrashlyticsService.parseOptions(Fixture.data("live_crashlytics_topOperatingSystems"))
        #expect(systems == [CrashFilterOption(value: value("macOS (26.6.2)"), count: 1)])
    }

    @Test func parsesDeviceOptions() throws {
        let live = try CrashlyticsService.parseOptions(Fixture.data("live_crashlytics_topDevices"))
        #expect(live == [CrashFilterOption(value: value("MacBook Air (M2, 2022)", ["Apple (Mac14,2)"]), count: 1)])

        let data = Data(#"""
        {"groups":[
          {"subgroups":[
            {"metrics":[{"eventsCount":"2"}],"device":{"marketingName":"iPad mini","displayName":"Apple (iPad16,2)"}},
            {"metrics":[{"eventsCount":"9"}],"device":{"marketingName":"No name sent"}}]},
          {"subgroups":[
            {"metrics":[{"eventsCount":"3"}],"device":{"marketingName":"iPad mini","displayName":"Apple (iPad16,1)"}},
            {"metrics":[{"eventsCount":"4"}],"device":{"displayName":"Apple (Mac1,1)"}}]}]}
        """#.utf8)
        #expect(try CrashlyticsService.parseOptions(data) == [
            CrashFilterOption(value: value("iPad mini", ["Apple (iPad16,1)", "Apple (iPad16,2)"]), count: 5),
            CrashFilterOption(value: value("Apple (Mac1,1)"), count: 4),
        ])
    }

    @Test(arguments: [(AppPlatform.ios, "topAppleDevices"), (.android, "topAndroidDevices")])
    func rowOptionsIgnoreTheirOwnFilter(platform: AppPlatform, report: String) async throws {
        var filters = CrashFilters()
        filters[.versions] = value("1.0 (42)")
        filters[.devices] = value("iPad", ["Apple (iPad1,1)"])
        let transport = StubTransport()
        let app = ProjectApp(id: "app", displayName: "App", identifier: "x", platform: platform)
        _ = try await service(transport).filterOptions(.devices, projectNumber: "123", app: app, range: .last7,
                                                       filters: filters, now: now)
        let url = try #require(transport.requests.first?.url)
        #expect(url.path.hasSuffix("/reports/\(report)"))
        #expect(items(url, "filter.version.display_names") == ["1.0 (42)"])
        #expect(items(url, "filter.device.display_names") == [])
        #expect(items(url, "page_size") == ["100"])
    }

    @Test func filteredEventNeverFallsBackToSample() async throws {
        var filters = CrashFilters()
        filters[.versions] = value("1.0 (42)")
        let empty = StubTransport()
        let event = try await service(empty).latestEvent(projectNumber: "123", appID: ios.id, issueID: "i",
                                                         sampleEvent: "projects/123/apps/a/events/e", range: .last7,
                                                         now: now, filters: filters)
        #expect(event == nil)
        #expect(empty.requests.count == 1)

        let failing = StubTransport([.response(status: 500, body: Data("{}".utf8))])
        await #expect(throws: GoogleAPIError.self) {
            try await service(failing).latestEvent(projectNumber: "123", appID: ios.id, issueID: "i",
                                                   sampleEvent: "projects/123/apps/a/events/e", range: .last7,
                                                   now: now, filters: filters)
        }
        #expect(failing.requests.count == 1)
    }

    @Test func summaryJoinsLabels() {
        var filters = CrashFilters()
        #expect(filters.isEmpty)
        filters[.operatingSystems] = value("iOS (18.1)")
        filters[.versions] = value("4.2.0 (42)")
        filters[.devices] = value("iPad Pro")
        #expect(filters.summary == "4.2.0 (42) · iPad Pro · iOS (18.1)")
        #expect(filters.removing(.devices).summary == "4.2.0 (42) · iOS (18.1)")
        #expect(!filters.isEmpty)
    }
}
