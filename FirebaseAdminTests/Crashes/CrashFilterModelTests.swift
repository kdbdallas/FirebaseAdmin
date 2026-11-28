import Foundation
import Testing
@testable import FirebaseAdmin

/// Answers each report by name; replies can be changed between loads.
private final class RowTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private var replies: [String: (Int, Data)] = [:]
    var requests: [URLRequest] { lock.withLock { recorded } }

    func set(_ report: String, status: Int = 200, _ body: String) {
        lock.withLock { replies[report] = (status, Data(body.utf8)) }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: (Int, Data) = lock.withLock {
            recorded.append(request)
            return replies[request.url!.lastPathComponent] ?? (200, Data("{}".utf8))
        }
        return (reply.1, HTTPURLResponse(url: request.url!, statusCode: reply.0, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor @Suite struct CrashFilterModelTests {
    private let key = CrashesKey(accountID: "a", projectID: "p", appID: "app", range: .last28)
    private let app = ProjectApp(id: "app", displayName: "App", identifier: "x", platform: .ios)
    private let transport = RowTransport()
    private var client: GoogleAPIClient { GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()) }

    private func versions(_ names: [String]) -> String {
        let groups = names.enumerated().map {
            #"{"version":{"displayName":"\#($0.element)"},"metrics":[{"eventsCount":"\#(100 - $0.offset)"}]}"#
        }
        return #"{"groups":[\#(groups.joined(separator: ","))]}"#
    }

    private func devices(_ models: [String]) -> String {
        let subgroups = models.map {
            #"{"metrics":[{"eventsCount":"1"}],"device":{"marketingName":"iPad mini","displayName":"\#($0)"}}"#
        }
        return #"{"groups":[{"subgroups":[\#(subgroups.joined(separator: ","))]}]}"#
    }

    private func load(_ model: CrashFilterModel, force: Bool = false) async {
        await model.loadOptions(client: client, key: key, projectNumber: "123", app: app, force: force)
    }

    private func reports(from start: Int) -> [String] {
        transport.requests.dropFirst(start).map { $0.url!.lastPathComponent }.sorted()
    }

    private func value(_ label: String) -> CrashFilterValue { CrashFilterValue(label: label, apiValues: [label]) }

    @Test func toggleSelectsReplacesAndClears() {
        let model = CrashFilterModel()
        model.toggle(value("1.0"), in: .versions)
        #expect(model.filters[.versions]?.label == "1.0")
        model.toggle(value("2.0"), in: .versions)
        #expect(model.filters[.versions]?.label == "2.0")
        model.toggle(value("2.0"), in: .versions)
        #expect(model.filters.isEmpty)
        model.toggle(value("iOS (18)"), in: .operatingSystems)
        model.clear()
        #expect(model.filters.isEmpty)
    }

    @Test func changingOneRowReloadsOnlyTheOthers() async {
        let model = CrashFilterModel()
        await load(model)
        #expect(transport.requests.count == 3)
        model.toggle(value("1.0"), in: .versions)
        await load(model)
        #expect(reports(from: 3) == ["topAppleDevices", "topOperatingSystems"])
    }

    @Test func forceReloadsEveryRow() async {
        let model = CrashFilterModel()
        await load(model)
        await load(model)
        #expect(transport.requests.count == 3)
        await load(model, force: true)
        #expect(transport.requests.count == 6)
    }

    @Test func selectedValueStaysVisible() async {
        let names = (1...7).map { "\($0).0" }
        transport.set("topVersions", versions(names))
        let model = CrashFilterModel()
        await load(model)
        #expect(model.chips(.versions).map(\.id) == Array(names.prefix(5)))
        model.toggle(value("7.0"), in: .versions)
        #expect(model.chips(.versions).map(\.id) == Array(names.prefix(5)) + ["7.0"])
        #expect(model.chips(.versions).last?.count == 94)
        #expect(model.allOptions(.versions).count == 7)

        transport.set("topVersions", versions(["1.0"]))
        await load(model, force: true)
        #expect(model.chips(.versions).map(\.id) == ["1.0", "7.0"])
        #expect(model.chips(.versions).last?.count == nil)
    }

    @Test func countsHiddenWhileStale() async {
        transport.set("topVersions", versions(["1.0"]))
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)"]))
        let model = CrashFilterModel()
        #expect(model.allOptions(.versions).isEmpty)
        await load(model)
        model.toggle(value("1.0"), in: .versions)
        #expect(model.chips(.versions).map(\.count) == [100])
        #expect(model.chips(.devices).map(\.id) == ["iPad mini"])
        #expect(model.chips(.devices).map(\.count) == [nil])
    }

    @Test func selectionPicksUpNewModels() async throws {
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)"]))
        let model = CrashFilterModel()
        await load(model)
        model.toggle(try #require(model.chips(.devices).first).value, in: .devices)
        #expect(model.filters[.devices]?.apiValues == ["Apple (iPad16,1)"])
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)", "Apple (iPad16,2)"]))
        await load(model, force: true)
        #expect(model.filters[.devices]?.apiValues == ["Apple (iPad16,1)", "Apple (iPad16,2)"])
    }

    /// Picks the device while a version filter hides one of its models, then lifts the version.
    private func selectNarrowDeviceThenClearVersion() async throws -> CrashFilterModel {
        let model = CrashFilterModel()
        model.toggle(value("1.0"), in: .versions)
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)"]))
        await load(model)
        #expect(model.deviceCoverage(for: key) == .complete)
        model.toggle(try #require(model.chips(.devices).first).value, in: .devices)
        #expect(model.deviceCoverage(for: key) == .complete)
        model.toggle(value("1.0"), in: .versions)
        return model
    }

    @Test func clearingAnotherFilterWidensTheDevice() async throws {
        let model = try await selectNarrowDeviceThenClearVersion()
        // The narrow list must not be shown as "iPad mini" while the other model is unknown.
        #expect(model.deviceCoverage(for: key) == .pending)
        let before = CrashesQuery(key: key, filters: model.filters)
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)", "Apple (iPad16,2)"]))
        await load(model)
        #expect(model.filters[.devices]?.apiValues == ["Apple (iPad16,1)", "Apple (iPad16,2)"])
        #expect(CrashesQuery(key: key, filters: model.filters) != before)
        #expect(model.deviceCoverage(for: key) == .complete)
    }

    @Test func unverifiedDeviceSelectionReportsTheFailure() async throws {
        let model = try await selectNarrowDeviceThenClearVersion()
        transport.set("topAppleDevices", status: 500, "{}")
        await load(model)
        guard case .failed = model.deviceCoverage(for: key) else {
            Issue.record("expected a failure, got \(model.deviceCoverage(for: key))")
            return
        }
    }

    @Test func narrowerRowKeepsTheSelection() async throws {
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)", "Apple (iPad16,2)"]))
        let model = CrashFilterModel()
        await load(model)
        model.toggle(try #require(model.chips(.devices).first).value, in: .devices)
        let selected = model.filters
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)"]))
        await load(model, force: true)
        #expect(model.filters == selected)
        #expect(model.deviceCoverage(for: key) == .complete)
    }

    @Test func failedRowKeepsOthers() async {
        transport.set("topVersions", status: 500, "{}")
        transport.set("topAppleDevices", devices(["Apple (iPad16,1)"]))
        let model = CrashFilterModel()
        model.toggle(value("1.0"), in: .versions)
        await load(model)
        #expect(model.state(.versions).error != nil)
        #expect(model.state(.devices).value?.count == 1)
        #expect(model.chips(.versions).map(\.id) == ["1.0"])
    }
}
