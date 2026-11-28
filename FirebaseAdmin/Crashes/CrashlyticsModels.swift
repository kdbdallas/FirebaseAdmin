import Foundation

enum CrashReport: String, Sendable {
    case topIssues, topVersions, topOperatingSystems, topAppleDevices, topAndroidDevices
}

/// A dimension the Crashes list can be filtered by.
enum CrashFilterRow: CaseIterable, Hashable, Identifiable, Sendable {
    case versions, devices, operatingSystems

    var id: Self { self }

    var title: String {
        switch self {
        case .versions: "Versions"
        case .devices: "Devices"
        case .operatingSystems: "OS"
        }
    }

    /// The Crashlytics query parameter that filters by this row.
    var parameter: String {
        switch self {
        case .versions: "filter.version.display_names"
        case .devices: "filter.device.display_names"
        case .operatingSystems: "filter.operating_system.display_names"
        }
    }
}

/// A selectable value: what is shown, and the names Crashlytics filters on. A device's marketing
/// name can cover several models.
struct CrashFilterValue: Hashable, Sendable {
    let label: String
    /// Sorted.
    let apiValues: [String]
}

struct CrashFilterOption: Identifiable, Equatable, Sendable {
    let value: CrashFilterValue
    /// Events; nil when it isn't known for the current filters.
    var count: Int?
    var id: String { value.label }
}

/// At most one selected value per row; rows combine with AND.
struct CrashFilters: Hashable, Sendable {
    private var selected: [CrashFilterRow: CrashFilterValue] = [:]

    subscript(row: CrashFilterRow) -> CrashFilterValue? {
        get { selected[row] }
        set { selected[row] = newValue }
    }

    var isEmpty: Bool { selected.isEmpty }

    func removing(_ row: CrashFilterRow) -> CrashFilters {
        var copy = self
        copy[row] = nil
        return copy
    }

    /// The selected names, in row order.
    var summary: String {
        CrashFilterRow.allCases.compactMap { self[$0]?.label }.joined(separator: " · ")
    }
}

struct CrashIssue: Identifiable, Sendable, Hashable {
    enum ErrorType: String, Sendable {
        case fatal = "FATAL", nonFatal = "NON_FATAL", anr = "ANR", unknown
    }

    let id: String
    let title: String
    let subtitle: String?
    let errorType: ErrorType
    let eventsCount: Int
    let impactedUsers: Int
    let firstSeenVersion: String?
    let lastSeenVersion: String?
    /// Resource name of a representative event, used as a fallback when the events list fails.
    var sampleEvent: String? = nil
}

struct CrashEvent: Sendable, Equatable {
    let eventTime: Date?
    let appVersion: String?
    let device: String?
    let osVersion: String?
    let stackTrace: String
}

/// What the Crashes section shows for one app and range.
struct CrashSummary: Sendable, Equatable {
    var issues: [CrashIssue]
    /// App-wide crash-free users percentage (0 to 100), when Crashlytics reports it; never set for
    /// a filtered list.
    var crashFreeUsers: Double? = nil
}

/// The latest event and per-issue version breakdown shown in the issue detail.
struct IssueDetail: Sendable, Equatable {
    var event: CrashEvent?
    var versions: [NamedCount]
}

extension CrashIssue.ErrorType {
    var label: String {
        switch self {
        case .fatal: "Fatal"
        case .nonFatal: "Non-fatal"
        case .anr: "ANR"
        case .unknown: "Unknown"
        }
    }
}

extension CrashIssue {
    /// "1.0" or "1.0 – 1.2" when the issue spans versions.
    var versionSpan: String? {
        switch (firstSeenVersion, lastSeenVersion) {
        case let (first?, last?): first == last ? first : "\(first) – \(last)"
        case let (first?, nil): first
        case let (nil, last?): last
        default: nil
        }
    }
}
