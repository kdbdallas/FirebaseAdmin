import Foundation

enum CrashReport: String, Sendable {
    case topIssues, topVersions, topOperatingSystems, topAppleDevices, topAndroidDevices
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
    var versions: [NamedCount]
    var devices: [NamedCount]
    /// App-wide crash-free users percentage (0 to 100), when Crashlytics reports it.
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
