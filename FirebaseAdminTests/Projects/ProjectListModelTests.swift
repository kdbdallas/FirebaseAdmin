import Foundation
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct ProjectListModelTests {
    private func service(_ ids: [String], delay: Duration = .zero) -> FirebaseManagementService {
        let items = ids.map { #"{"projectId":"\#($0)","projectNumber":"1","displayName":"\#($0.uppercased())"}"# }
        let body = Data(#"{"results":[\#(items.joined(separator: ","))]}"#.utf8)
        return FirebaseManagementService(client: GoogleAPIClient(
            transport: DelayedTransport(body: body, delay: delay), tokens: FakeTokenProvider()))
    }

    @Test func switchingAccountsNeverShowsTheOldAccountsProjects() async {
        let model = ProjectListModel()
        let slowA = Task { await model.load(using: service(["a-project"], delay: .milliseconds(200)), accountID: "A") }
        try? await Task.sleep(for: .milliseconds(20))
        await model.load(using: service(["b-project"]), accountID: "B")
        await slowA.value
        #expect(model.visible().map(\.id) == ["b-project"])
    }

    @Test func visibleAppliesSearch() async {
        let model = ProjectListModel()
        await model.load(using: service(["northwind-notification-token", "contoso-notification-token"]), accountID: "A")
        #expect(model.visible().count == 2)
        model.searchText = "northwind"
        #expect(model.visible().map(\.id) == ["northwind-notification-token"])
    }

    @Test func failedRefreshStillResolvesProjects() async {
        let body = Data(#"{"results":[{"projectId":"northwind","projectNumber":"1","displayName":"Northwind"}]}"#.utf8)
        let transport = StubTransport([.response(status: 200, body: body), .failure(URLError(.notConnectedToInternet))])
        let service = FirebaseManagementService(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()))
        let model = ProjectListModel()
        await model.load(using: service, accountID: "A")
        await model.load(using: service, accountID: "A")
        #expect(model.project(id: "northwind")?.displayName == "Northwind")
        #expect(model.visible().map(\.id) == ["northwind"])
        guard case .network = model.refreshError else { Issue.record("expected a network refresh error, got \(String(describing: model.refreshError))"); return }
    }

    @Test func resetClearsProjects() async {
        let model = ProjectListModel()
        await model.load(using: service(["x"]), accountID: "A")
        model.reset()
        #expect(model.visible().isEmpty)
        guard case .idle = model.projects else { Issue.record("expected idle, got \(model.projects)"); return }
    }
}

private struct DelayedTransport: HTTPTransport {
    let body: Data
    let delay: Duration
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        if delay > .zero {
            // Deliberately ignores cancellation so the stale response really arrives late.
            let seconds = Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() }
            }
        }
        return (body, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}
