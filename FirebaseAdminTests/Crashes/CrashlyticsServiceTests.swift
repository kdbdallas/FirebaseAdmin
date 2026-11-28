import Foundation
import Testing
@testable import FirebaseAdmin

/// Answers each report by the last path component, so concurrent requests need no ordering.
private final class ReportRoutingTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        let name = request.url!.lastPathComponent
        let data = ["topIssues", "topVersions", "topAppleDevices"].contains(name)
            ? Fixture.data("live_crashlytics_" + (name == "topAppleDevices" ? "topDevices" : name)) : Data("{}".utf8)
        return (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct CrashlyticsServiceTests {
    private let now = ISO8601DateFormatter().date(from: "2026-11-27T12:00:00Z")!

    @Test func reportURLHasExactParams() {
        let u = CrashlyticsService.reportURL(projectNumber: "123", appID: "1:123:ios:abc", report: .topIssues, range: .last7, now: now)
        let c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
        #expect(c.host == "firebasecrashlytics.googleapis.com")
        #expect(c.path == "/v1alpha/projects/123/apps/1:123:ios:abc/reports/topIssues")
        #expect(c.queryItems?.first { $0.name == "filter.interval.start_time" }?.value == "2026-11-20T12:05:00Z")
        #expect(c.queryItems?.first { $0.name == "filter.interval.end_time" }?.value == "2026-11-27T12:00:00Z")
        #expect(c.queryItems?.first { $0.name == "page_size" }?.value == "25")
    }

    @Test func ninetyDayStartStaysInsideTheLimit() {
        let u = CrashlyticsService.reportURL(projectNumber: "123", appID: "a", report: .topVersions, range: .last90, now: now)
        let start = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "filter.interval.start_time" }!.value!
        let date = ISO8601DateFormatter().date(from: start)!
        #expect(now.timeIntervalSince(date) < 90 * 86_400)
    }

    @Test func eventsURLFiltersByIssue() {
        let u = CrashlyticsService.eventsURL(projectNumber: "123", appID: "1:123:ios:abc", issueID: "iss", range: .last28, now: now)
        let c = URLComponents(url: u, resolvingAgainstBaseURL: false)!
        #expect(c.path == "/v1alpha/projects/123/apps/1:123:ios:abc/events")
        #expect(c.queryItems?.first { $0.name == "filter.issue.id" }?.value == "iss")
    }

    @Test func decodesTopIssuesFixture() throws {
        let issues = try CrashlyticsService.parseIssues(Fixture.data("live_crashlytics_topIssues"))
        #expect(issues.count == 1)
        #expect(issues[0].eventsCount == 1)
        #expect(issues[0].impactedUsers == 1)
        #expect(issues[0].errorType == .fatal)
        #expect(issues[0].subtitle == "EXC_BREAKPOINT")
        #expect(issues[0].versionSpan == "1.0")
        #expect(issues[0].sampleEvent?.contains("/events/") == true)
    }

    @Test func crashFreeUsersIsAppWideAndUnscaled() throws {
        #expect(try CrashlyticsService.parseCrashFreeUsers(Fixture.data("live_crashlytics_topIssues")) == 50)
        let empty = Data(#"{"name":"n","displayName":"d","usage":"u"}"#.utf8)
        #expect(try CrashlyticsService.parseCrashFreeUsers(empty) == nil)
    }

    @Test func issueVersionsRequestCarriesIssueFilter() async throws {
        let transport = StubTransport([.response(status: 200, body: Fixture.data("live_crashlytics_topVersions"))])
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        let versions = try await CrashlyticsService(client: client)
            .issueVersions(projectNumber: "123", appID: "1:123:ios:abc", issueID: "iss1", range: .last7, now: now)
        #expect(versions == [NamedCount(name: "1.0 (42)", count: 1)])
        let c = URLComponents(url: try #require(transport.requests.first?.url), resolvingAgainstBaseURL: false)!
        #expect(c.path == "/v1alpha/projects/123/apps/1:123:ios:abc/reports/topVersions")
        #expect(c.queryItems?.first { $0.name == "filter.issue.id" }?.value == "iss1")
        #expect(c.queryItems?.first { $0.name == "filter.interval.start_time" }?.value == "2026-11-20T12:05:00Z")
    }

    @Test func emptyReportIsNotAnError() throws {
        let data = Data(#"{"name":"projects/123/apps/a/reports/topIssues","displayName":"Top Issues","usage":"x"}"#.utf8)
        #expect(try CrashlyticsService.parseIssues(data).isEmpty)
        #expect(try CrashlyticsService.parseBreakdown(data).isEmpty)
    }

    @Test func unknownErrorTypeIsTolerated() throws {
        let data = Data(#"{"groups":[{"issue":{"id":"i","title":"t","errorType":"SOMETHING_NEW"},"metrics":[{"eventsCount":"3"}]}]}"#.utf8)
        let issue = try #require(try CrashlyticsService.parseIssues(data).first)
        #expect(issue.errorType == .unknown)
        #expect(issue.eventsCount == 3)
        #expect(issue.impactedUsers == 0)
    }

    @Test func deviceReportFollowsPlatform() {
        #expect(CrashlyticsService.deviceReport(for: .android) == .topAndroidDevices)
        #expect(CrashlyticsService.deviceReport(for: .ios) == .topAppleDevices)
        let u = CrashlyticsService.reportURL(projectNumber: "123", appID: "a", report: CrashlyticsService.deviceReport(for: .android), range: .last7, now: now)
        #expect(u.path.hasSuffix("/reports/topAndroidDevices"))
    }

    @Test func breakdownFixtures() throws {
        let versions = try CrashlyticsService.parseBreakdown(Fixture.data("live_crashlytics_topVersions"))
        #expect(versions == [NamedCount(name: "1.0 (42)", count: 1)])
        let systems = try CrashlyticsService.parseBreakdown(Fixture.data("live_crashlytics_topOperatingSystems"))
        #expect(systems.first?.name == "macOS (26.6.2)")
        // The live crash came from a Mac, so the device name is not an iPhone.
        let devices = try CrashlyticsService.parseBreakdown(Fixture.data("live_crashlytics_topDevices"))
        #expect(devices.count == 1)
        #expect(devices[0].name.contains("MacBook Air"))
        #expect(devices[0].count == 1)
    }

    @Test func issueFixture() throws {
        let issue = try CrashlyticsService.parseIssue(Fixture.data("live_crashlytics_issue"))
        #expect(issue.id == "0000000000000000000000000000a001")
        #expect(issue.title.contains("SettingsView"))
    }

    @Test func stackTraceFromEventFixture() throws {
        let events = try CrashlyticsService.parseEvents(Fixture.data("live_crashlytics_events"))
        let event = try #require(events.first)
        #expect(event.stackTrace.hasPrefix("Crashed: com.apple.main-thread"))
        #expect(event.stackTrace.contains("closure #1 in closure #1 in SettingsView.body.getter — SettingsView.swift:17"))
        #expect(event.appVersion == "1.0 (42)")
        #expect(event.osVersion == "macOS (26.6.2)")
        #expect(event.device?.contains("MacBook Air") == true)
        #expect(event.eventTime != nil)
    }

    @Test func requestsUseDefaultQuotaAndProjectNumber() async throws {
        let transport = ReportRoutingTransport()
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider(), quotaModes: [.crashlytics: .oauthClientProject])
        let app = ProjectApp(id: "1:123:ios:abc", displayName: "App", identifier: "com.example.Demo", platform: .ios)
        let summary = try await CrashlyticsService(client: client).summary(projectNumber: "123", app: app, range: .last7, now: now)
        #expect(summary.issues.count == 1)
        #expect(transport.requests.count == 1)
        for request in transport.requests {
            #expect(request.value(forHTTPHeaderField: "x-goog-user-project") == nil)
            #expect(request.url!.path.hasPrefix("/v1alpha/projects/123/apps/1:123:ios:abc/reports/"))
        }
    }

    @Test func latestEventFallsBackToSampleEvent() async throws {
        let error = Data(#"{"error":{"code":404,"message":"nope","status":"NOT_FOUND"}}"#.utf8)
        let list = try #require(JSONSerialization.jsonObject(with: Fixture.data("live_crashlytics_events")) as? [String: Any])
        let sample = try #require((list["events"] as? [[String: Any]])?.first)
        let transport = StubTransport([
            .response(status: 404, body: error),
            .response(status: 200, body: try JSONSerialization.data(withJSONObject: sample)),
        ])
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        let event = try await CrashlyticsService(client: client).latestEvent(
            projectNumber: "123", appID: "a", issueID: "i", sampleEvent: "projects/123/apps/a/events/e1", range: .last7, now: now)
        #expect(event?.stackTrace.isEmpty == false)
        #expect(transport.requests[1].url!.path == "/v1alpha/projects/123/apps/a/events/e1")
    }
}
