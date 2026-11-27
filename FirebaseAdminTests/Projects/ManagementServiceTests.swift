import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct ManagementServiceTests {
    private func make(_ replies: [StubTransport.Reply]) -> (GoogleAPIClient, StubTransport) {
        let transport = StubTransport(replies)
        return (GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()), transport)
    }

    private func ok(_ fixture: String) -> StubTransport.Reply {
        .response(status: 200, body: Fixture.data(fixture))
    }

    @Test func listProjectsFollowsPagesAndTrimsNames() async throws {
        let (client, transport) = make([ok("projects_page1"), ok("projects_page2")])
        let p = try await FirebaseManagementService(client: client).listProjects()
        #expect(p.count == 3)
        #expect(p.contains { $0.displayName == "Contoso Notification Token" })
        #expect(transport.requests[0].url!.query!.contains("pageSize=100"))
        #expect(transport.requests[1].url!.query!.contains("pageToken=N"))
    }

    @Test func listAppsMergesAndSorts() async throws {
        // Android is answered first by the stub order only if requested first; requests are made in ios, android order.
        let (client, _) = make([ok("ios_apps"), ok("android_apps")])
        let apps = try await FirebaseManagementService(client: client).listApps(projectID: "p")
        #expect(apps.map(\.platform) == [.ios, .android])
        #expect(apps[0].identifier == "com.x.y")
        #expect(apps[0].id == "1:123:ios:abc")
    }

    @Test func listAppsHandlesEmptyResponses() async throws {
        let (client, _) = make([])
        let apps = try await FirebaseManagementService(client: client).listApps(projectID: "p")
        #expect(apps.isEmpty)
    }

    @Test func analyticsLinkStripsPropertyPrefix() async throws {
        let (client, _) = make([ok("analytics_details")])
        let link = try await FirebaseManagementService(client: client).analyticsLink(projectID: "p")
        #expect(link?.propertyID == "123456789")
        #expect(link?.streams == [AnalyticsStream(streamID: "987", appID: "1:123:ios:abc")])
    }

    @Test func analyticsLinkNilWhenNotLinked() async throws {
        let (client, _) = make([.response(status: 404, body: Data("{}".utf8))])
        let link = try await FirebaseManagementService(client: client).analyticsLink(projectID: "p")
        #expect(link == nil)
    }

    @Test func billingStatusMapping() async {
        let (client, transport) = make([
            ok("billing_enabled"), ok("billing_disabled"),
            .response(status: 403, body: Data("{}".utf8)),
        ])
        let service = BillingService(client: client)
        #expect(await service.status(projectID: "p") == .billed(accountID: "01AB23-CDEF45-678901"))
        #expect(await service.status(projectID: "p") == .noBilling)
        #expect(await service.status(projectID: "p") == .unknown)
        #expect(transport.requests[0].url!.absoluteString == "https://cloudbilling.googleapis.com/v1/projects/p/billingInfo")
    }

    @Test func ledgerKeys() {
        #expect(BillingStatus.billed(accountID: "X").ledgerKey(projectID: "p") == "billingAccounts/X")
        #expect(BillingStatus.noBilling.ledgerKey(projectID: "p") == "sandbox:p")
        #expect(BillingStatus.unknown.ledgerKey(projectID: "p") == "unknown:p")
        #expect(!BillingStatus.noBilling.canCharge)
        #expect(BillingStatus.unknown.canCharge)
        #expect(BillingStatus.billed(accountID: "X").canCharge)
    }
}
