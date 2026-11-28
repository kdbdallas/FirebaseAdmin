import Foundation
import Testing
@testable import FirebaseAdmin

/// Routes by URL substring so tests do not depend on request order.
private final class RoutingTransport: HTTPTransport, @unchecked Sendable {
    struct Route { var contains: String; var status: Int; var body: String }

    private let lock = NSLock()
    private var routes: [Route]
    private var recorded: [URLRequest] = []

    init(_ routes: [Route]) { self.routes = routes }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        let route: Route = lock.withLock {
            recorded.append(request)
            return routes.first { url.contains($0.contains) } ?? Route(contains: "", status: 200, body: "{}")
        }
        let http = HTTPURLResponse(url: request.url!, statusCode: route.status, httpVersion: nil, headerFields: nil)!
        return (Data(route.body.utf8), http)
    }
}

private let okRoutes: [RoutingTransport.Route] = [
    .init(contains: "/iosApps", status: 200,
          body: #"{"apps":[{"appId":"1:123:ios:abc","displayName":"App","bundleId":"com.example.app"}]}"#),
    .init(contains: "/androidApps", status: 200, body: "{}"),
    .init(contains: "analyticsDetails", status: 200,
          body: #"{"analyticsProperty":{"id":"properties/999"},"streamMappings":[]}"#),
    .init(contains: ":runReport", status: 200, body: #"{"rows":[{"metricValues":[{"value":"5"}]}]}"#),
    .init(contains: "topIssues", status: 200, body: #"{"issues":[]}"#),
    .init(contains: ":send", status: 200, body: #"{"name":"projects/p/messages/validate"}"#),
    .init(contains: "billingInfo", status: 200,
          body: #"{"billingEnabled":true,"billingAccountName":"billingAccounts/ABC"}"#),
    .init(contains: "/remoteConfig", status: 200, body: #"{"parameters":{"a":{"defaultValue":{"value":"1"}}}}"#),
    .init(contains: "/tables/events", status: 200,
          body: #"{"timePartitioning":{"type":"DAY","field":"event_timestamp"},"schema":{"fields":[{"name":"event_name"},{"name":"duration"}]}}"#),
    .init(contains: "/tables", status: 200, body: #"{"tables":[{"tableReference":{"tableId":"events"}}]}"#),
]

private func makeRunner(_ transport: RoutingTransport) -> (DiagnosticsRunner, URL) {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)")
    let runner = DiagnosticsRunner(
        makeClient: { modes in
            GoogleAPIClient(transport: transport, tokens: FakeTokenProvider(), quotaModes: modes)
        },
        outputDirectory: dir)
    return (runner, dir.appendingPathComponent(project.id))
}

private let project = FirebaseProject(id: "demo-notification-token", number: "123", displayName: "Demo")

@Suite struct DiagnosticsRunnerTests {
    @Test(arguments: ["", ".", "..", "../x", "a/b", "a b", "p\u{0000}"])
    func rejectsUnsafeProjectIDsWithoutWriting(id: String) async {
        let transport = RoutingTransport(okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: FirebaseProject(id: id, number: "1", displayName: "X"))
        #expect(checks.count == 1)
        if case .failed = checks[0].outcome {} else { Issue.record("expected failure") }
        #expect(!FileManager.default.fileExists(atPath: runner.outputDirectory.path))
        #expect(transport.requests.isEmpty)
    }

    @Test func savesUnderPerProjectDirectory() async throws {
        let (runner, dir) = makeRunner(RoutingTransport(okRoutes))
        let other = FirebaseProject(id: "other-project", number: "456", displayName: "Other")
        _ = await runner.run(project: project)
        _ = await runner.run(project: other)
        let root = dir.deletingLastPathComponent()
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("demo-notification-token/fcm.json").path))
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("other-project/fcm.json").path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("fcm.json").path))
    }

    @Test func allEndpointsPass() async throws {
        let transport = RoutingTransport(okRoutes)
        let (runner, dir) = makeRunner(transport)
        let checks = await runner.run(project: project)

        #expect(checks.map(\.id) == [
            "management", "analytics", "crashlytics-default", "crashlytics-targetProject",
            "fcm", "billing", "remote-config", "bigquery",
        ])
        for check in checks {
            guard case .passed = check.outcome else {
                Issue.record("\(check.id) did not pass: \(check.outcome)")
                continue
            }
        }
        if case let .passed(summary) = checks.last?.outcome {
            #expect(summary.contains("event_timestamp"))
            #expect(summary.contains("event_name"))
        }

        // validate_only must always be true for FCM.
        let fcm = try #require(transport.requests.first { $0.url!.absoluteString.contains(":send") })
        let body = try #require(fcm.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["validate_only"] as? Bool == true)

        // Only the second crashlytics call carries the user-project header.
        let crash = transport.requests.filter { $0.url!.absoluteString.contains("topIssues") }
        #expect(crash.count == 2)
        #expect(crash[0].value(forHTTPHeaderField: "x-goog-user-project") == nil)
        #expect(crash[1].value(forHTTPHeaderField: "x-goog-user-project") == "demo-notification-token")
        #expect(crash[0].url!.absoluteString.contains("projects/123/apps/1:123:ios:abc/reports/topIssues"))

        // Diagnostics only reads Remote Config; it never publishes.
        let rc = try #require(transport.requests.first { $0.url!.absoluteString.contains("/remoteConfig") })
        #expect(rc.httpMethod == "GET")
        if case let .passed(summary) = checks.first(where: { $0.id == "remote-config" })?.outcome {
            #expect(summary.contains("1 parameter(s)"))
        } else {
            Issue.record("remote-config should pass")
        }
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("remote-config.json").path))

        // Raw bodies are saved for fixture capture.
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("analytics.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("fcm.json").path))
    }

    private static let groupBody = """
    {"groups":[{"issue":{"id":"abc123","name":"projects/123/apps/1:123:ios:abc/issues/abc123","sampleEvent":"projects/123/apps/1:123:ios:abc/events/ev1"}}]}
    """

    @Test func extraCrashlyticsResponsesAreSaved() async throws {
        let transport = RoutingTransport([
            .init(contains: "reports/topIssues", status: 200, body: Self.groupBody),
            .init(contains: "/issues/abc123", status: 200, body: #"{"id":"abc123"}"#),
            .init(contains: "/events?", status: 200, body: #"{"events":[]}"#),
        ] + okRoutes)
        let (runner, dir) = makeRunner(transport)
        let checks = await runner.run(project: project)
        for name in ["topVersions", "topOperatingSystems", "topDevices", "issue", "events"] {
            #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("crashlytics-\(name).json").path), "\(name)")
        }
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("crashlytics-sampleEvent.json").path))
        let urls = transport.requests.map { $0.url!.absoluteString }
        #expect(urls.contains { $0.contains("reports/topAppleDevices") })
        let events = try #require(urls.first { $0.contains("/events?") })
        #expect(events.contains("filter.issue.id=abc123") && events.contains("page_size=3") && events.contains("filter.interval.start_time="))
        guard case let .passed(summary) = checks.first(where: { $0.id == "crashlytics-default" })?.outcome else {
            Issue.record("crashlytics-default should pass"); return
        }
        #expect(summary.contains("topVersions OK") && summary.contains("events OK"))
        // The target-project check stays a plain topIssues call.
        #expect(urls.filter { $0.contains("reports/topVersions") }.count == 1)
    }

    @Test func eventsFailureFallsBackToSampleEventAndOthersStillPass() async throws {
        let transport = RoutingTransport([
            .init(contains: "reports/topIssues", status: 200, body: Self.groupBody),
            .init(contains: "/events?", status: 404, body: #"{"error":{"code":404,"message":"nope","status":"NOT_FOUND"}}"#),
            .init(contains: "/events/ev1", status: 200, body: #"{"name":"ev1"}"#),
        ] + okRoutes)
        let (runner, dir) = makeRunner(transport)
        let checks = await runner.run(project: project)
        for check in checks {
            guard case .passed = check.outcome else { Issue.record("\(check.id): \(check.outcome)"); continue }
        }
        guard case let .passed(summary) = checks.first(where: { $0.id == "crashlytics-default" })?.outcome else { return }
        #expect(summary.contains("events failed") && summary.contains("sampleEvent OK"))
        let events = try Data(contentsOf: dir.appendingPathComponent("crashlytics-events.json"))
        #expect(String(decoding: events, as: UTF8.self).contains("error"))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("crashlytics-sampleEvent.json").path))
    }

    @Test func disabledAnalyticsFailsButOthersStillRun() async throws {
        let disabled = """
        {"error":{"code":403,"message":"API disabled","status":"PERMISSION_DENIED","details":[{"reason":"SERVICE_DISABLED","metadata":{"service":"analyticsdata.googleapis.com"}}]}}
        """
        let transport = RoutingTransport([.init(contains: ":runReport", status: 403, body: disabled)] + okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: project)

        guard case let .failed(message) = checks.first(where: { $0.id == "analytics" })?.outcome else {
            Issue.record("analytics should fail"); return
        }
        #expect(message.contains("analyticsdata.googleapis.com"))
        for check in checks where check.id != "analytics" {
            guard case .passed = check.outcome else {
                Issue.record("\(check.id) should still pass: \(check.outcome)"); continue
            }
        }
    }

    @Test func noAppsFailsBothCrashlyticsChecks() async {
        let transport = RoutingTransport([
            .init(contains: "/iosApps", status: 200, body: "{}"),
            .init(contains: "/androidApps", status: 200, body: "{}"),
        ] + okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: project)
        for id in ["crashlytics-default", "crashlytics-targetProject"] {
            #expect(checks.first { $0.id == id }?.outcome == .failed("No apps in this project"))
        }
    }

    @Test func missingPerformanceExportPasses() async {
        let transport = RoutingTransport([
            .init(contains: "firebase_performance", status: 404, body: #"{"error":{"code":404,"message":"Not found: Dataset","status":"NOT_FOUND"}}"#),
        ] + okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: project)
        #expect(checks.last?.outcome == .passed("Performance export not enabled"))
    }

    @Test func missingRemoteConfigTemplatePassesWithZeroParameters() async {
        let transport = RoutingTransport([
            .init(contains: "/remoteConfig", status: 404, body: #"{"error":{"code":404,"message":"Not found","status":"NOT_FOUND"}}"#),
        ] + okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: project)
        guard case let .passed(summary) = checks.first(where: { $0.id == "remote-config" })?.outcome else {
            Issue.record("remote-config should pass on 404"); return
        }
        #expect(summary.contains("0 parameter(s)"))
    }

    @Test func billingFailureShowsReason() async {
        let transport = RoutingTransport([
            .init(contains: "billingInfo", status: 403,
                  body: #"{"error":{"code":403,"message":"Billing denied","status":"PERMISSION_DENIED"}}"#),
        ] + okRoutes)
        let (runner, _) = makeRunner(transport)
        let checks = await runner.run(project: project)
        guard case let .failed(message) = checks.first(where: { $0.id == "billing" })?.outcome else {
            Issue.record("billing should fail"); return
        }
        #expect(message.contains("Billing denied"))
    }

    @Test func rawBodiesAreSavedExactly() async throws {
        let body = #"{"billingEnabled":true,"billingAccountName":"billingAccounts/ABC","extra":  1}"#
        let transport = RoutingTransport([.init(contains: "billingInfo", status: 200, body: body)] + okRoutes)
        let (runner, dir) = makeRunner(transport)
        _ = await runner.run(project: project)
        #expect(try Data(contentsOf: dir.appendingPathComponent("billing.json")) == Data(body.utf8))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("management-iosApps.json").path))
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("management-androidApps.json").path))
    }

    @Test func bigQuery404WritesFile() async {
        let transport = RoutingTransport([
            .init(contains: "firebase_performance", status: 404, body: #"{"error":{"code":404,"message":"Not found: Dataset","status":"NOT_FOUND"}}"#),
        ] + okRoutes)
        let (runner, dir) = makeRunner(transport)
        _ = await runner.run(project: project)
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("bigquery.json").path))
    }

    @Test func saveFailureAppearsInSummary() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("blocker-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        let transport = RoutingTransport(okRoutes)
        let runner = DiagnosticsRunner(
            makeClient: { GoogleAPIClient(transport: transport, tokens: FakeTokenProvider(), quotaModes: $0) },
            outputDirectory: file.appendingPathComponent("sub"))
        let checks = await runner.run(project: project)
        guard case let .passed(summary) = checks.first(where: { $0.id == "fcm" })?.outcome else {
            Issue.record("fcm should pass"); return
        }
        #expect(summary.contains("save failed"))
    }
}
