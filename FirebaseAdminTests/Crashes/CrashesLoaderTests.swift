import Foundation
import Testing
@testable import FirebaseAdmin

/// Answers a version-filtered `topIssues` with that version's issue, slowly for version A.
private final class VersionTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { recorded.append(request) }
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let version = items.first { $0.name == "filter.version.display_names" }?.value ?? "all"
        if version == "A" { try? await Task.sleep(for: .milliseconds(150)) }
        let body = #"{"groups":[{"issue":{"id":"\#(version)","title":"t"},"metrics":[{"eventsCount":"1","crashFreeUsersPercentage":90}]}]}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor @Suite struct CrashesLoaderTests {
    private let key = CrashesKey(accountID: "a", projectID: "p", appID: "app", range: .last7)
    private let app = ProjectApp(id: "app", displayName: "App", identifier: "x", platform: .ios)

    private func query(_ version: String?) -> CrashesQuery {
        var filters = CrashFilters()
        filters[.versions] = version.map { CrashFilterValue(label: $0, apiValues: [$0]) }
        return CrashesQuery(key: key, filters: filters)
    }

    private func client(_ transport: any HTTPTransport) -> GoogleAPIClient {
        GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
    }

    @Test func unfilteredSummaryKeepsCrashFreeUsers() async {
        let transport = VersionTransport()
        let loader = CrashesLoader()
        await loader.load(client: client(transport), query: query(nil), projectNumber: "123", app: app)
        #expect(loader.summary.state.value?.crashFreeUsers == 90)
        #expect(transport.requests.count == 1)
    }

    @Test func filteredSummaryHidesCrashFreeUsers() async {
        let loader = CrashesLoader()
        await loader.load(client: client(VersionTransport()), query: query("B"), projectNumber: "123", app: app)
        #expect(loader.summary.state.value?.issues.map(\.id) == ["B"])
        #expect(loader.summary.state.value?.crashFreeUsers == nil)
    }

    @Test func staleFilteredIssuesAreDropped() async throws {
        let transport = VersionTransport()
        let loader = CrashesLoader()
        let client = client(transport)
        let slow = Task { await loader.load(client: client, query: query("A"), projectNumber: "123", app: app) }
        try await Task.sleep(for: .milliseconds(30))
        await loader.load(client: client, query: query("B"), projectNumber: "123", app: app)
        await slow.value
        #expect(loader.summary.key == query("B"))
        #expect(loader.summary.state.value?.issues.map(\.id) == ["B"])
    }

    @Test func issueDetailCarriesFilters() async {
        let transport = VersionTransport()
        let loader = IssueDetailLoader()
        await loader.load(client: client(transport), key: IssueDetailKey(query: query("B"), issueID: "i"),
                          projectNumber: "123", appID: "app", sampleEvent: "projects/123/apps/app/events/e")
        let paths = transport.requests.map { $0.url!.lastPathComponent }.sorted()
        #expect(paths == ["events", "topVersions"])
        for request in transport.requests {
            #expect(request.url!.query()?.contains("filter.version.display_names=B") == true)
        }
        #expect(loader.detail.state.value?.event == nil)
    }
}
