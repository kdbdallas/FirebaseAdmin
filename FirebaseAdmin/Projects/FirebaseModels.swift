import Foundation

struct FirebaseProject: Identifiable, Hashable, Codable, Sendable {
    /// The project ID (e.g. `my-app-1234`).
    let id: String
    let number: String
    /// Trimmed display name; falls back to the project ID when empty.
    let displayName: String
}

enum AppPlatform: String, Codable, Sendable { case ios, android }

struct ProjectApp: Identifiable, Hashable, Sendable {
    /// The Firebase app ID, e.g. `1:123:ios:abc`.
    let id: String
    let displayName: String
    /// Bundle ID (iOS) or package name (Android).
    let identifier: String
    let platform: AppPlatform
}

struct AnalyticsStream: Hashable, Sendable {
    let streamID: String
    let appID: String?
}

struct AnalyticsLink: Hashable, Sendable {
    /// Numeric GA4 property ID with the `properties/` prefix removed.
    let propertyID: String
    let streams: [AnalyticsStream]
}

enum BillingStatus: Hashable, Sendable {
    case noBilling
    case billed(accountID: String)
    case unknown

    static let unknownLedgerPrefix = "unknown:"

    func ledgerKey(projectID: String) -> String {
        switch self {
        case let .billed(accountID): "billingAccounts/\(accountID)"
        case .noBilling: "sandbox:\(projectID)"
        case .unknown: Self.unknownLedgerPrefix + projectID
        }
    }

    var canCharge: Bool {
        if case .noBilling = self { false } else { true }
    }
}
