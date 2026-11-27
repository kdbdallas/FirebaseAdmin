import Foundation

/// GoogleSQL for the four Performance reports, written against the documented Performance
/// Monitoring export schema (one table per app in `firebase_performance`).
///
/// Every query filters the partition column (so dry runs and real jobs scan only the selected
/// range) and `event_timestamp` (so the range is exact). Days are bucketed in US Pacific time,
/// like the Firebase console.
enum PerformanceQueries {
    static let topLimit = 25

    /// `com.example.app` (iOS) → `com_example_app_IOS`; Android uses `_ANDROID`.
    static func tableName(for app: ProjectApp) -> String {
        app.identifier.replacingOccurrences(of: ".", with: "_") + (app.platform == .ios ? "_IOS" : "_ANDROID")
    }

    /// The listed table for `app`, compared case-insensitively with any other punctuation in the
    /// identifier (e.g. `-`) treated as `_`. Uses the listed spelling so queries name the real table.
    static func matchingTable(for app: ProjectApp, in tables: [String]) -> String? {
        let expected = normalized(tableName(for: app))
        return tables.first { normalized($0) == expected }
    }

    /// App start (`_app_start` duration trace): p50/p90 per Pacific day.
    /// Columns: day (yyyy-MM-dd), samples, p50_us, p90_us.
    static func appStart(table: String, partitionColumn: String, days: Int) -> String {
        """
        SELECT
          FORMAT_DATE('%Y-%m-%d', DATE(event_timestamp, 'America/Los_Angeles')) AS day,
          COUNT(*) AS samples,
          APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(50)] AS p50_us,
          APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(90)] AS p90_us
        FROM \(source(table))
        WHERE \(range(partitionColumn, days))
          AND event_type = 'DURATION_TRACE'
          AND event_name = '_app_start'
        GROUP BY day
        ORDER BY day
        """
    }

    /// Network requests by URL pattern: top 25 by count.
    /// Columns: url_pattern, requests, p50_us, p90_us, success_rate (response code 200–399).
    /// Latency is `network_info.response_completed_time_us`, which the export documents as
    /// microseconds after `event_timestamp` (the request start) when the response completed.
    static func network(table: String, partitionColumn: String, days: Int) -> String {
        """
        SELECT
          event_name AS url_pattern,
          COUNT(*) AS requests,
          APPROX_QUANTILES(network_info.response_completed_time_us, 100)[OFFSET(50)] AS p50_us,
          APPROX_QUANTILES(network_info.response_completed_time_us, 100)[OFFSET(90)] AS p90_us,
          COUNTIF(network_info.response_code BETWEEN 200 AND 399) / COUNT(*) AS success_rate
        FROM \(source(table))
        WHERE \(range(partitionColumn, days))
          AND event_type = 'NETWORK_REQUEST'
        GROUP BY event_name
        ORDER BY requests DESC
        LIMIT \(topLimit)
        """
    }

    /// Screen rendering by screen trace name: top 25 by count.
    /// Columns: screen, samples, slow_ratio, frozen_ratio.
    static func screens(table: String, partitionColumn: String, days: Int) -> String {
        """
        SELECT
          event_name AS screen,
          COUNT(*) AS samples,
          AVG(trace_info.screen_info.slow_frame_ratio) AS slow_ratio,
          AVG(trace_info.screen_info.frozen_frame_ratio) AS frozen_ratio
        FROM \(source(table))
        WHERE \(range(partitionColumn, days))
          AND event_type = 'SCREEN_TRACE'
        GROUP BY event_name
        ORDER BY samples DESC
        LIMIT \(topLimit)
        """
    }

    /// Custom code traces (built-in traces start with `_`): top 25 by count.
    /// Columns: trace, samples, p50_us, p90_us.
    static func customTraces(table: String, partitionColumn: String, days: Int) -> String {
        """
        SELECT
          event_name AS trace,
          COUNT(*) AS samples,
          APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(50)] AS p50_us,
          APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(90)] AS p90_us
        FROM \(source(table))
        WHERE \(range(partitionColumn, days))
          AND event_type = 'DURATION_TRACE'
          AND event_name NOT LIKE '\\\\_%'
        GROUP BY event_name
        ORDER BY samples DESC
        LIMIT \(topLimit)
        """
    }

    // MARK: - Private

    private static func source(_ table: String) -> String {
        "`\(Self.dataset).\(sanitized(table))`"
    }

    private static let dataset = BigQueryService.dataset

    /// Ingestion-time partitions hold events that arrived on or after their timestamp, so a
    /// partition lower bound at the start of the first day keeps every event in range.
    private static func range(_ partitionColumn: String, _ days: Int) -> String {
        let column = partitionColumn == "_PARTITIONTIME" ? partitionColumn : "`\(sanitized(partitionColumn))`"
        return """
        \(column) >= TIMESTAMP_TRUNC(TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL \(days) DAY), DAY)
            AND event_timestamp >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL \(days) DAY)
        """
    }

    /// Identifiers come from BigQuery's own table list, but never let one end its backtick quote.
    private static func sanitized(_ identifier: String) -> String {
        identifier.filter { $0 != "`" && $0 != "\\" }
    }

    private static func normalized(_ name: String) -> String {
        String(name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }
}
