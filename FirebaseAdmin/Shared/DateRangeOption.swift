import Foundation

/// The date range shared by Analytics, Performance and Crashes.
enum DateRangeOption: Int, CaseIterable, Sendable, Identifiable {
    case last7 = 7, last28 = 28, last90 = 90

    var id: Int { rawValue }
    var days: Int { rawValue }
    var label: String { "Last \(rawValue) days" }

    /// GA4 Data API relative dates for the selected period (today is excluded because it's incomplete).
    var analyticsCurrent: (start: String, end: String) {
        ("\(days)daysAgo", "yesterday")
    }

    /// The equally long period immediately before `analyticsCurrent`.
    var analyticsPrevious: (start: String, end: String) {
        ("\(2 * days)daysAgo", "\(days + 1)daysAgo")
    }

    /// `now − n days + 5 minutes` … `now`. The margin keeps a 90-day Crashlytics start strictly
    /// inside the API's 90-day limit.
    func interval(now: Date) -> (start: Date, end: Date) {
        (now.addingTimeInterval(-TimeInterval(days * 86_400) + 300), now)
    }
}
