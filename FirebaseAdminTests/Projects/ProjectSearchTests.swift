import Testing
@testable import FirebaseAdmin

@Suite struct ProjectSearchTests {
    @Test func matchesNameOrIDCaseInsensitive() {
        let all = [FirebaseProject(id: "northwind-notification-token", number: "1", displayName: "Northwind Notification Token"),
                   FirebaseProject(id: "contoso-notification-token", number: "2", displayName: "Contoso Notification Token")]
        #expect(ProjectSearch.filter(all, query: "northwind").map(\.id) == ["northwind-notification-token"])
        #expect(ProjectSearch.filter(all, query: "CONTOSO-NOTIF").count == 1)
        #expect(ProjectSearch.filter(all, query: "  ").map(\.displayName) == ["Contoso Notification Token", "Northwind Notification Token"])
    }

    @Test func ignoresDiacritics() {
        let all = [FirebaseProject(id: "cafe", number: "1", displayName: "Café Rouge")]
        #expect(ProjectSearch.filter(all, query: "cafe").count == 1)
        #expect(ProjectSearch.filter(all, query: "CAFÉ").count == 1)
    }
}
