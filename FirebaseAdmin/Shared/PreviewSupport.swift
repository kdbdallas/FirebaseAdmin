#if DEBUG
import Foundation
import SwiftData

/// Sample accounts, projects and apps for SwiftUI previews and the `-PreviewData` launch
/// argument (Debug builds only), so the shell can be inspected without signing in.
enum PreviewData {
    static let accounts: [GoogleAccount] = [
        GoogleAccount(id: "preview-1", email: "alex@example.com", name: "Alex", pictureURL: nil),
        GoogleAccount(id: "preview-2", email: "work@example.com", name: "Work", pictureURL: nil),
    ]

    static let projects: [FirebaseProject] = [
        FirebaseProject(id: "northwind-notification-token", number: "100000000001", displayName: "Northwind Notification Token"),
        FirebaseProject(id: "contoso-notification-token", number: "100000000002", displayName: "Contoso Notification Token"),
        FirebaseProject(id: "acme-shop-prod", number: "100000000003", displayName: "Acme Shop"),
        FirebaseProject(id: "acme-shop-staging", number: "100000000004", displayName: "Acme Shop (Staging)"),
        FirebaseProject(id: "field-notes-1a2b3", number: "100000000005", displayName: "Field Notes"),
        FirebaseProject(id: "recipe-box-9f8e7", number: "100000000006", displayName: "Recipe Box"),
    ]

    static let apps: [ProjectApp] = [
        ProjectApp(id: "1:100000000001:ios:abc", displayName: "Northwind", identifier: "com.example.northwind", platform: .ios),
        ProjectApp(id: "1:100000000001:android:def", displayName: "Northwind", identifier: "com.example.northwind", platform: .android),
        ProjectApp(id: "1:100000000002:ios:ghi", displayName: "Contoso", identifier: "com.example.contoso", platform: .ios),
        ProjectApp(id: "1:100000000003:ios:jkl", displayName: "Acme Shop", identifier: "com.acme.shop", platform: .ios),
        ProjectApp(id: "1:100000000004:ios:mno", displayName: "Acme Shop Staging", identifier: "com.acme.shop.staging", platform: .ios),
        ProjectApp(id: "1:100000000005:ios:pqr", displayName: "Field Notes", identifier: "com.example.fieldnotes", platform: .ios),
    ]

    /// Services with two signed-in accounts (the second one needing sign-in) that answer
    /// Firebase Management requests from the sample data above.
    @MainActor static func services(signedIn: Bool = true) -> AppServices {
        let suite = "FirebaseAdmin.preview"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let store = PreviewSecureStore(signedIn ? accounts : [])
        let accountStore = AccountStore(store: store, endpoint: PreviewTokenEndpoint(),
                                        authenticator: PreviewAuthenticator(),
                                        config: OAuthConfig(clientID: "preview.apps.googleusercontent.com"),
                                        defaults: defaults)
        if signedIn { accountStore.markNeedsSignIn(accounts[1].id) }
        let services = AppServices(accounts: accountStore, transport: PreviewTransport(), defaults: defaults)
        services.billingByProject = [
            projects[0].id: .noBilling,
            projects[2].id: .billed(accountID: "01AB23-CDEF45-678901"),
            projects[4].id: .billed(accountID: "09ZZ99-OVER00-000000"),
        ]
        services.quotaBoard.update(propertyID: "111", projectName: projects[2].displayName, quota: PropertyQuota(
            tokensPerDay: .init(consumed: 40_000, remaining: 160_000), tokensPerHour: .init(consumed: 1_000, remaining: 11_000)))
        services.quotaBoard.update(propertyID: "222", projectName: projects[0].displayName, quota: PropertyQuota(
            tokensPerDay: .init(consumed: 170_000, remaining: 30_000), tokensPerHour: .init(consumed: 2_000, remaining: 10_000)))
        return services
    }

    /// In-memory store with one favorite and one recent project for the first account, plus
    /// this month's BigQuery usage for the Performance states in `PreviewPerformanceData`.
    @MainActor static func container() -> ModelContainer {
        // In-memory creation with a fixed schema cannot reasonably fail.
        let container = try! PersistenceController.makeContainer(.memory)
        let context = container.mainContext
        context.insert(FavoriteProject(accountEmail: accounts[0].email, projectID: projects[0].id,
                                       displayName: projects[0].displayName))
        context.insert(RecentProject(accountEmail: accounts[0].email, projectID: projects[2].id,
                                     displayName: projects[2].displayName, lastSection: "crashes"))
        PreviewPerformanceData.ledgerEntries(now: .now).forEach(context.insert)
        try? context.save()
        return container
    }
}

private final class PreviewSecureStore: SecureStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: StoredAccount]

    init(_ accounts: [GoogleAccount]) {
        items = Dictionary(uniqueKeysWithValues: accounts.map {
            ($0.id, StoredAccount(account: $0, refreshToken: "preview-refresh"))
        })
    }

    func loadAll() throws -> [StoredAccount] { lock.withLock { Array(items.values) } }
    func save(_ a: StoredAccount) throws { lock.withLock { items[a.account.id] = a } }
    func delete(id: String) throws { lock.withLock { _ = items.removeValue(forKey: id) } }
}

private struct PreviewTokenEndpoint: TokenEndpointing {
    func exchange(code: String, verifier: String, config: OAuthConfig) async throws -> TokenResponse {
        throw AuthError.cancelled
    }
    func refresh(refreshToken: String, config: OAuthConfig) async throws -> TokenResponse {
        TokenResponse(accessToken: "preview", expiresIn: 3600, refreshToken: nil, idToken: nil)
    }
    func revoke(token: String) async {}
}

private struct PreviewAuthenticator: WebAuthenticating {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL { throw AuthError.cancelled }
}

/// Answers Firebase Management API calls from `PreviewData`.
private struct PreviewTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await Task.sleep(for: .milliseconds(300))
        let url = request.url!
        if let (status, data) = PreviewPerformanceData.response(for: request) {
            return (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }
        let path = url.path()
        let body: Any
        if path.hasSuffix("/projects") {
            body = ["results": PreviewData.projects.map {
                ["projectId": $0.id, "projectNumber": $0.number, "displayName": $0.displayName]
            }]
        } else if path.hasSuffix("/iosApps") || path.hasSuffix("/androidApps") {
            let platform: AppPlatform = path.hasSuffix("/iosApps") ? .ios : .android
            let projectID = url.pathComponents.dropLast().last ?? ""
            let number = PreviewData.projects.first { $0.id == projectID }?.number ?? "-"
            let apps = PreviewData.apps.filter { $0.platform == platform && $0.id.contains(":\(number):") }
            body = ["apps": apps.map {
                ["appId": $0.id, "displayName": $0.displayName,
                 platform == .ios ? "bundleId" : "packageName": $0.identifier]
            }]
        } else if path.hasSuffix("/analyticsDetails") {
            // Only the first project is linked to Analytics; the others show the empty state.
            let projectID = url.pathComponents.dropLast().last ?? ""
            body = projectID == PreviewData.projects[0].id
                ? ["analyticsProperty": ["id": "properties/123456789"],
                   "streamMappings": [["app": "projects/\(projectID)/apps/\(PreviewData.apps[0].id)", "streamId": "1001"],
                                      ["app": "projects/\(projectID)/apps/\(PreviewData.apps[1].id)", "streamId": "1002"]]]
                : [String: Any]()
        } else if path.hasSuffix("/messages:send") {
            // Never reaches Google: a fake message name so the composer can be inspected offline.
            let projectID = url.pathComponents.dropLast().last ?? ""
            body = ["name": "projects/\(projectID)/messages/0:1700000000000000%preview"]
        } else if path.contains("/reports/") || path.contains("/issues/") || path.hasSuffix("/events") {
            let name = path.hasSuffix("/events") ? "events" : path.contains("/issues/") ? "issue"
                : path.hasSuffix("/topVersions") ? "topVersions" : path.hasSuffix("/topOperatingSystems") ? "topOperatingSystems"
                : path.hasSuffix("/topIssues") ? "topIssues" : "topDevices"
            // Sanitized live Crashlytics responses (compiled into Debug builds only).
            let data = Data(PreviewCrashlyticsData.body(name).utf8)
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        } else if path.hasSuffix("/metadata") {
            body = ["dimensions": [["apiName": "customEvent:item_name", "uiName": "Item name"]]]
        } else if path.hasSuffix(":runReport") {
            body = Self.runReport(request.httpBody)
        } else {
            body = [String: Any]()
        }
        let data = try JSONSerialization.data(withJSONObject: body)
        return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    /// A GA4 `runReport` answer shaped by the request's first dimension (none means the KPI report).
    private static func runReport(_ requestBody: Data?) -> [String: Any] {
        let request = (requestBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        let dimension = ((request["dimensions"] as? [[String: String]])?.first?["name"]) ?? ""
        let scale = request["dimensionFilter"] == nil ? 1.0 : 0.6
        func row(_ dims: [String], _ metrics: [Double]) -> [String: Any] {
            ["dimensionValues": dims.map { ["value": $0] },
             "metricValues": metrics.map { ["value": String(Int(($0 * scale).rounded()))] }]
        }
        let sample = AnalyticsOverview.sample
        let rows: [[String: Any]]
        switch dimension {
        case "date":
            let days = DateFormatter()
            days.dateFormat = "yyyyMMdd"
            days.timeZone = TimeZone(identifier: "UTC")
            days.locale = Locale(identifier: "en_US_POSIX")
            rows = sample.dailyActiveUsers.map { row([days.string(from: $0.date)], [Double($0.value)]) }
        case "eventName": rows = sample.topEvents.map { row([$0.name], [Double($0.count)]) }
        case "platform": rows = sample.platforms.map { row([$0.name], [Double($0.count)]) }
        case "appVersion": rows = sample.appVersions.map { row([$0.name], [Double($0.count)]) }
        case "country": rows = sample.countries.map { row([$0.name], [Double($0.count)]) }
        case "unifiedScreenName":
            rows = [row(["Home", "HomeView"], [201_400]), row(["Product", "ProductView"], [98_200]),
                    row(["(not set)", "SettingsView"], [41_900]), row(["Cart", "CartView"], [22_300]),
                    row(["Checkout", "CheckoutView"], [9_800])]
        case "customEvent:item_name":
            rows = [row(["Blue mug"], [310]), row(["(not set)"], [120]), row(["Tote bag"], [95])]
        default:
            // activeUsers, newUsers, sessions, userEngagementDuration (total seconds), eventCount
            rows = [row(["date_range_0"], [12_840, 2_310, 41_020, 12_840 * 95, 1_204_000]),
                    row(["date_range_1"], [11_200, 2_900, 39_500, 11_200 * 95, 1_100_000])]
        }
        return ["rows": rows, "rowCount": rows.count, "kind": "analyticsData#runReport",
                "propertyQuota": ["tokensPerDay": ["consumed": 170_000, "remaining": 30_000],
                                  "tokensPerHour": ["consumed": 400, "remaining": 39_600]]]
    }
}
#endif
