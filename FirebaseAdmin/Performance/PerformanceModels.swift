import Foundation

/// App start time for one US Pacific day. `date` is that calendar day at midnight UTC, so it
/// labels correctly when formatted in UTC.
struct AppStartDay: Identifiable, Hashable, Sendable {
    let date: Date
    let samples: Int
    let p50Micros: Int64?
    let p90Micros: Int64?

    var id: Date { date }

    /// Rows of `PerformanceQueries.appStart`: day, samples, p50_us, p90_us.
    static func parse(_ rows: [[String?]]) -> [AppStartDay] {
        rows.compactMap { row in
            guard let date = row.cell(0).flatMap(Self.dayDate) else { return nil }
            return AppStartDay(date: date, samples: row.int(1) ?? 0, p50Micros: row.int64(2), p90Micros: row.int64(3))
        }
    }

    private static func dayDate(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        return utc.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

/// Network requests for one URL pattern.
struct NetworkPattern: Identifiable, Hashable, Sendable {
    let pattern: String
    let requests: Int
    let p50Micros: Int64?
    let p90Micros: Int64?
    /// Share of requests with a 200–399 response code (0...1).
    let successRate: Double?

    var id: String { pattern }

    /// Rows of `PerformanceQueries.network`: url_pattern, requests, p50_us, p90_us, success_rate.
    static func parse(_ rows: [[String?]]) -> [NetworkPattern] {
        rows.compactMap { row in
            guard let pattern = row.cell(0) else { return nil }
            return NetworkPattern(pattern: pattern, requests: row.int(1) ?? 0, p50Micros: row.int64(2),
                                  p90Micros: row.int64(3), successRate: row.double(4))
        }
    }
}

/// Screen rendering for one screen trace (`_st_<screen>`).
struct ScreenRendering: Identifiable, Hashable, Sendable {
    let name: String
    let count: Int
    /// Average share of slow frames (0...1).
    let slowFrameRatio: Double?
    /// Average share of frozen frames (0...1).
    let frozenFrameRatio: Double?

    var id: String { name }
    var displayName: String { name.hasPrefix("_st_") ? String(name.dropFirst(4)) : name }

    /// Rows of `PerformanceQueries.screens`: screen, samples, slow_ratio, frozen_ratio.
    static func parse(_ rows: [[String?]]) -> [ScreenRendering] {
        rows.compactMap { row in
            guard let name = row.cell(0) else { return nil }
            return ScreenRendering(name: name, count: row.int(1) ?? 0, slowFrameRatio: row.double(2),
                                   frozenFrameRatio: row.double(3))
        }
    }
}

/// Durations of one custom code trace.
struct TraceDuration: Identifiable, Hashable, Sendable {
    let name: String
    let count: Int
    let p50Micros: Int64?
    let p90Micros: Int64?

    var id: String { name }

    /// Rows of `PerformanceQueries.customTraces`: trace, samples, p50_us, p90_us.
    static func parse(_ rows: [[String?]]) -> [TraceDuration] {
        rows.compactMap { row in
            guard let name = row.cell(0) else { return nil }
            return TraceDuration(name: name, count: row.int(1) ?? 0, p50Micros: row.int64(2), p90Micros: row.int64(3))
        }
    }
}

/// The four Performance reports for one app and range, plus what the load cost.
struct PerformanceReport: Sendable, Equatable {
    var appStart: [AppStartDay]
    var network: [NetworkPattern]
    var screens: [ScreenRendering]
    var customTraces: [TraceDuration]
    /// Sum of the dry-run estimates for this load's queries.
    var bytesProcessed: Int64
    /// Sum of the bytes billed (as recorded in the usage ledger) for this load's queries.
    var bytesBilled: Int64

    var isEmpty: Bool { appStart.isEmpty && network.isEmpty && screens.isEmpty && customTraces.isEmpty }
}

/// Display formatting shared by the Performance views.
enum PerformanceFormat {
    /// `812 ms`, `1.73 s`, `0.9 ms`; `—` when missing.
    static func duration(micros: Int64?) -> String {
        guard let micros else { return "—" }
        let ms = Double(micros) / 1000
        if ms < 1 { return "\(ms.formatted(.number.precision(.fractionLength(0...1)))) ms" }
        if ms < 1000 { return "\(Int(ms.rounded())) ms" }
        return "\((ms / 1000).formatted(.number.precision(.fractionLength(0...2)))) s"
    }

    /// Binary (IEC) units to match how BigQuery bills: `10 MiB`, `839.7 GiB`, `1.01 TiB`.
    static func bytes(_ bytes: Int64) -> String {
        let units = ["bytes", "KiB", "MiB", "GiB", "TiB", "PiB"]
        var value = Double(max(bytes, 0))
        var unit = 0
        while value >= 1024, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        // TiB totals sit near the 1 TiB free tier, so keep enough digits to tell 1.01 from 1.
        let number = value.formatted(.number.precision(.fractionLength(0...(unit >= 4 ? 2 : 1))))
        return "\(number) \(units[unit])"
    }

    /// `$3.13`; amounts under a cent read "less than $0.01".
    static func usd(_ amount: Decimal) -> String {
        if amount > 0, amount < Decimal(string: "0.01")! { return "less than $0.01" }
        return amount.formatted(.currency(code: "USD"))
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0...1)))
    }
}

private extension Array where Element == String? {
    func cell(_ index: Int) -> String? { indices.contains(index) ? self[index] : nil }
    func int64(_ index: Int) -> Int64? {
        guard let text = cell(index) else { return nil }
        // BigQuery may print large or averaged numbers as floats ("1.2E7").
        return Int64(text) ?? Double(text).flatMap { $0.isFinite ? Int64(exactly: $0.rounded()) : nil }
    }
    func int(_ index: Int) -> Int? { int64(index).map { Int(clamping: $0) } }
    func double(_ index: Int) -> Double? { cell(index).flatMap(Double.init) }
}
