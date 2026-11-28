import Foundation

/// Body of a GA4 Data API `properties.runReport` call.
struct RunReportRequest: Encodable, Sendable, Equatable {
    struct DateRange: Encodable, Sendable, Equatable {
        let startDate: String
        let endDate: String
    }

    struct Dimension: Encodable, Sendable, Equatable { let name: String }
    struct Metric: Encodable, Sendable, Equatable { let name: String }

    struct DimensionFilter: Encodable, Sendable, Equatable {
        struct Filter: Encodable, Sendable, Equatable {
            struct StringFilter: Encodable, Sendable, Equatable {
                let value: String
                /// GA4 ignores case by default, which would mix `Login` into `login`.
                let caseSensitive = true
            }
            let fieldName: String
            let stringFilter: StringFilter
        }

        struct Group: Encodable, Sendable, Equatable { let expressions: [DimensionFilter] }

        /// Exactly one of `filter` and `andGroup` is set.
        var filter: Filter?
        var andGroup: Group?

        /// Rows whose `field` is exactly `value`.
        static func exact(_ field: String, _ value: String) -> DimensionFilter {
            DimensionFilter(filter: .init(fieldName: field, stringFilter: .init(value: value)))
        }

        /// Restricts a report to one data stream.
        static func stream(_ id: String) -> DimensionFilter { exact("streamId", id) }

        /// All of `filters` at once; nil when there are none.
        static func all(_ filters: [DimensionFilter]) -> DimensionFilter? {
            filters.count > 1 ? DimensionFilter(andGroup: .init(expressions: filters)) : filters.first
        }
    }

    struct OrderBy: Encodable, Sendable, Equatable {
        struct DimensionOrder: Encodable, Sendable, Equatable { let dimensionName: String }
        struct MetricOrder: Encodable, Sendable, Equatable { let metricName: String }
        var dimension: DimensionOrder?
        var metric: MetricOrder?
        var desc: Bool?

        static func dimension(_ name: String) -> OrderBy { OrderBy(dimension: .init(dimensionName: name)) }
        static func metricDescending(_ name: String) -> OrderBy {
            OrderBy(metric: .init(metricName: name), desc: true)
        }
    }

    var dateRanges: [DateRange]
    var dimensions: [Dimension] = []
    var metrics: [Metric]
    var dimensionFilter: DimensionFilter?
    var orderBys: [OrderBy]?
    /// An int64 in the API, sent as a string like protobuf JSON does.
    var limit: String?
    let returnPropertyQuota = true

    func encoded() throws -> Data {
        try JSONEncoder.google.encode(self)
    }
}

/// What is left of the property's Data API token budget.
struct PropertyQuota: Decodable, Sendable, Equatable {
    struct Status: Decodable, Sendable, Equatable {
        let consumed: Int
        let remaining: Int

        /// Share of the budget still available, nil when the budget is zero.
        var remainingFraction: Double? {
            let total = consumed + remaining
            return total > 0 ? Double(remaining) / Double(total) : nil
        }
    }

    let tokensPerDay: Status?
    let tokensPerHour: Status?

    /// The smaller of the daily and hourly remaining fractions.
    var lowestRemainingFraction: Double? {
        [tokensPerDay, tokensPerHour].compactMap { $0?.remainingFraction }.min()
    }

    var isLow: Bool { (lowestRemainingFraction ?? 1) < 0.20 }

    enum Window: Sendable, Equatable { case day, hour }

    /// The window with the lowest remaining fraction (the day on a tie) and its remaining share as
    /// a whole percent, rounded down. This is the budget that actually limits requests.
    var binding: (window: Window, percent: Int)? {
        let candidates: [(Window, Double)] = [(.day, tokensPerDay?.remainingFraction),
                                              (.hour, tokensPerHour?.remainingFraction)]
            .compactMap { window, fraction in fraction.map { (window, $0) } }
        guard let lowest = candidates.reduce(nil as (Window, Double)?, { best, next in
            guard let best else { return next }
            return next.1 < best.1 ? next : best
        }) else { return nil }
        return (lowest.0, Int((lowest.1 * 100).rounded(.down)))
    }

    /// Banner copy for a low quota, naming the binding window.
    var warningMessage: String? {
        guard isLow, let binding else { return nil }
        let unit = binding.window == .day ? "today's" : "this hour's"
        return "Analytics quota for this property is running low: \(binding.percent)% of \(unit) tokens left."
    }
}

struct KPI: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let value: Double
    let previous: Double?

    /// Relative change against the previous period; nil when there is nothing to compare with.
    var change: Double? {
        guard let previous, previous != 0 else { return nil }
        return (value - previous) / previous
    }
}

struct DailyPoint: Sendable, Equatable, Identifiable {
    /// Midnight UTC of the day.
    let date: Date
    let value: Int
    var id: Date { date }
}

struct NamedCount: Sendable, Equatable, Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

struct AnalyticsOverview: Sendable, Equatable {
    let kpis: [KPI]
    let dailyActiveUsers: [DailyPoint]
    let topEvents: [NamedCount]
    let platforms: [NamedCount]
    let appVersions: [NamedCount]
    let countries: [NamedCount]
    let quota: PropertyQuota?
}

/// The identity of one overview load.
struct AnalyticsKey: Hashable, Sendable {
    let propertyID: String
    let range: DateRangeOption
    let streamID: String?
}
