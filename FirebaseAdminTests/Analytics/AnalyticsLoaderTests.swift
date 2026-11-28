import Foundation
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct AnalyticsLoaderTests {
    @Test func returningDoesNotReloadTheOverview() async {
        let transport = StubTransport()
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        let loader = AnalyticsLoader()
        let key = AnalyticsKey(propertyID: "123", range: .last28, streamID: nil)

        await loader.loadOverviewIfNeeded(client: client, key: key, projectID: "p")
        await loader.loadOverviewIfNeeded(client: client, key: key, projectID: "p")
        #expect(transport.requests.count == 6)

        let other = AnalyticsKey(propertyID: "123", range: .last7, streamID: nil)
        await loader.loadOverviewIfNeeded(client: client, key: other, projectID: "p")
        #expect(transport.requests.count == 12)

        // Pull to refresh still reloads.
        await loader.loadOverview(client: client, key: other, projectID: "p")
        #expect(transport.requests.count == 18)
    }
}
