import Foundation

/// What kind of overview row was tapped.
enum DrillKind: Hashable, Sendable {
    case event, appVersion, platform, country

    /// The GA4 dimension that restricts a report to the tapped row.
    var filterField: String {
        switch self {
        case .event: "eventName"
        case .appVersion: "appVersion"
        case .platform: "platform"
        case .country: "country"
        }
    }

    /// What the row's total on the overview counts.
    var totalCaption: String { self == .event ? "events" : "active users" }
}

/// The tapped row.
struct DrillSubject: Hashable, Sendable {
    let kind: DrillKind
    let name: String
    let total: Int
}

/// An event parameter registered as a custom dimension in Google Analytics.
struct CustomDimension: Hashable, Sendable {
    let apiName: String
    let label: String

    /// `customEvent:name[event]` belongs to that event only; without brackets, to every event.
    func applies(to event: String) -> Bool {
        guard apiName.hasSuffix("]"), let open = apiName.firstIndex(of: "[") else { return true }
        return apiName[apiName.index(after: open)...].dropLast() == event[...]
    }
}

/// One way of breaking a row down.
enum BreakdownDimension: Hashable, Sendable {
    case events, screens, versions, platforms, countries
    case custom(CustomDimension)

    var label: String {
        switch self {
        case .events: "Events"
        case .screens: "Screens"
        case .versions: "Versions"
        case .platforms: "Platforms"
        case .countries: "Countries"
        case .custom(let dimension): dimension.label
        }
    }

    /// The GA4 dimensions the report groups by.
    var apiNames: [String] {
        switch self {
        case .events: ["eventName"]
        case .screens: ["unifiedScreenName", "unifiedScreenClass"]
        case .versions: ["appVersion"]
        case .platforms: ["platform"]
        case .countries: ["country"]
        case .custom(let dimension): [dimension.apiName]
        }
    }

    /// What is counted: an event's breakdowns count that event; other rows depend on the breakdown.
    func metric(for kind: DrillKind) -> (name: String, caption: String) {
        if kind == .event { return ("eventCount", "Events") }
        switch self {
        case .events, .custom: return ("eventCount", "Events")
        case .screens: return ("screenPageViews", "Views")
        case .versions, .platforms, .countries: return ("activeUsers", "Active users")
        }
    }

    static func options(for subject: DrillSubject, custom: [CustomDimension]) -> [BreakdownDimension] {
        switch subject.kind {
        case .event:
            [.screens, .versions, .platforms, .countries]
                + custom.filter { $0.applies(to: subject.name) }.map { .custom($0) }
        case .appVersion: [.events, .screens, .platforms, .countries]
        case .platform: [.events, .screens, .versions, .countries]
        case .country: [.events, .screens, .versions, .platforms]
        }
    }
}

struct BreakdownRow: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let subtitle: String?
    let count: Int
}

struct BreakdownResult: Equatable, Sendable {
    let rows: [BreakdownRow]
    let quota: PropertyQuota?
}
