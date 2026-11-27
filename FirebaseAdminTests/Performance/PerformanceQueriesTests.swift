import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct PerformanceQueriesTests {
    private func all(table: String = "t", partitionColumn: String = "_PARTITIONTIME", days: Int = 7) -> [String] {
        [PerformanceQueries.appStart(table: table, partitionColumn: partitionColumn, days: days),
         PerformanceQueries.network(table: table, partitionColumn: partitionColumn, days: days),
         PerformanceQueries.screens(table: table, partitionColumn: partitionColumn, days: days),
         PerformanceQueries.customTraces(table: table, partitionColumn: partitionColumn, days: days)]
    }

    @Test func tableName() {
        #expect(PerformanceQueries.tableName(for: .init(id: "1:1:ios:a", displayName: "A", identifier: "com.example.app", platform: .ios)) == "com_example_app_IOS")
        #expect(PerformanceQueries.tableName(for: .init(id: "1:1:android:a", displayName: "A", identifier: "com.example.app", platform: .android)) == "com_example_app_ANDROID")
    }

    @Test func matchingTableIgnoresCaseAndPunctuation() {
        let app = ProjectApp(id: "1:1:ios:a", displayName: "A", identifier: "com.example.my-app", platform: .ios)
        #expect(PerformanceQueries.matchingTable(for: app, in: ["com_example_my_app_ANDROID", "COM_EXAMPLE_MY_APP_IOS"]) == "COM_EXAMPLE_MY_APP_IOS")
        #expect(PerformanceQueries.matchingTable(for: app, in: ["com_example_other_IOS"]) == nil)
    }

    @Test func everyQueryHasPartitionPredicate() {
        for sql in all() {
            #expect(sql.contains("`firebase_performance.t`"))
            #expect(sql.contains("_PARTITIONTIME >="))
            #expect(sql.contains("INTERVAL 7 DAY"))
            #expect(sql.contains("event_timestamp >="))
        }
    }

    @Test func partitionColumnComesFromTheTable() {
        for sql in all(partitionColumn: "event_timestamp", days: 90) {
            #expect(!sql.contains("_PARTITIONTIME"))
            #expect(sql.contains("`event_timestamp` >="))
            #expect(sql.contains("INTERVAL 90 DAY"))
        }
    }

    @Test func appStartIsDailyPercentilesOfTheAppStartTrace() {
        let sql = PerformanceQueries.appStart(table: "t", partitionColumn: "_PARTITIONTIME", days: 28)
        #expect(sql.contains("event_type = 'DURATION_TRACE'"))
        #expect(sql.contains("event_name = '_app_start'"))
        #expect(sql.contains("APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(50)]"))
        #expect(sql.contains("APPROX_QUANTILES(trace_info.duration_us, 100)[OFFSET(90)]"))
        #expect(sql.contains("'America/Los_Angeles'"))
        #expect(sql.contains("GROUP BY day"))
    }

    @Test func networkIsTopPatternsWithSuccessRate() {
        let sql = PerformanceQueries.network(table: "t", partitionColumn: "_PARTITIONTIME", days: 7)
        #expect(sql.contains("event_type = 'NETWORK_REQUEST'"))
        // `response_completed_time_us` is microseconds after `event_timestamp` (the request start),
        // so it is the request's latency as is.
        #expect(sql.contains("APPROX_QUANTILES(network_info.response_completed_time_us, 100)[OFFSET(50)]"))
        #expect(sql.contains("APPROX_QUANTILES(network_info.response_completed_time_us, 100)[OFFSET(90)]"))
        #expect(sql.contains("network_info.response_code BETWEEN 200 AND 399"))
        #expect(sql.contains("GROUP BY event_name"))
        #expect(sql.contains("LIMIT 25"))
    }

    @Test func screensAverageSlowAndFrozenRatios() {
        let sql = PerformanceQueries.screens(table: "t", partitionColumn: "_PARTITIONTIME", days: 7)
        #expect(sql.contains("event_type = 'SCREEN_TRACE'"))
        #expect(sql.contains("AVG(trace_info.screen_info.slow_frame_ratio)"))
        #expect(sql.contains("AVG(trace_info.screen_info.frozen_frame_ratio)"))
        #expect(sql.contains("LIMIT 25"))
    }

    @Test func customTracesSkipBuiltInTraces() {
        let sql = PerformanceQueries.customTraces(table: "t", partitionColumn: "_PARTITIONTIME", days: 7)
        #expect(sql.contains("event_type = 'DURATION_TRACE'"))
        #expect(sql.contains(#"event_name NOT LIKE '\\_%'"#))
        #expect(sql.contains("LIMIT 25"))
    }

    /// Field paths of the Performance Monitoring export table, as published at
    /// https://firebase.google.com/docs/perf-mon/bigquery-export ("Detailed data schema").
    static let documentedColumns: Set<String> = [
        "event_timestamp", "app_display_version", "app_build_version", "os_version", "device_name",
        "country", "carrier", "radio_type", "custom_attributes", "custom_attributes.key",
        "custom_attributes.value", "event_type", "event_name", "parent_trace_name", "trace_info",
        "trace_info.duration_us", "trace_info.screen_info", "trace_info.screen_info.slow_frame_ratio",
        "trace_info.screen_info.frozen_frame_ratio", "trace_info.metric_info",
        "trace_info.metric_info.metric_value", "network_info", "network_info.response_code",
        "network_info.response_mime_type", "network_info.request_http_method",
        "network_info.request_payload_bytes", "network_info.response_payload_bytes",
        "network_info.request_completed_time_us", "network_info.response_initiated_time_us",
        "network_info.response_completed_time_us",
    ]

    @Test func queriesUseOnlyDocumentedColumns() throws {
        let nested = try Regex(#"\b(?:trace_info|network_info)(?:\.[a-z_]+)+"#)
        for sql in all() {
            let paths = sql.matches(of: nested).map { String(sql[$0.range]) }
            #expect(!paths.isEmpty)
            for path in paths {
                #expect(Self.documentedColumns.contains(path), "\(path) is not in the documented export schema")
            }
        }
    }

    @Test func tableFixtureMatchesTheDocumentedSchema() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: Fixture.data("bq_table_meta")) as? [String: Any])
        let schema = try #require(json["schema"] as? [String: Any])
        func paths(_ fields: [[String: Any]], prefix: String = "") -> [String] {
            fields.flatMap { field -> [String] in
                let name = prefix + (field["name"] as? String ?? "")
                return [name] + paths(field["fields"] as? [[String: Any]] ?? [], prefix: name + ".")
            }
        }
        #expect(Set(paths(schema["fields"] as? [[String: Any]] ?? [])) == Self.documentedColumns)
    }

    @Test func identifiersAreQuoted() {
        // Backticks inside a table name can't break out of the quoted identifier.
        let sql = PerformanceQueries.appStart(table: "a`b", partitionColumn: "_PARTITIONTIME", days: 7)
        #expect(sql.contains("`firebase_performance.ab`"))
    }
}

@Suite struct PerformanceModelsTests {
    @Test func parsesAppStartDays() throws {
        let days = AppStartDay.parse([["2026-11-25", "412", "812000", "1730000"], ["2026-11-26", "388", "790000", nil]])
        #expect(days.count == 2)
        #expect(days[0].samples == 412)
        #expect(days[0].p50Micros == 812_000)
        #expect(days[0].p90Micros == 1_730_000)
        #expect(days[1].p90Micros == nil)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        #expect(utc.dateComponents([.year, .month, .day], from: days[0].date) == DateComponents(year: 2026, month: 11, day: 25))
    }

    @Test func skipsRowsWithoutADay() {
        #expect(AppStartDay.parse([[nil, "1", "2", "3"], ["not-a-date", "1", "2", "3"]]).isEmpty)
    }

    @Test func parsesNetworkPatterns() {
        let rows = NetworkPattern.parse([["api.example.com/v1/items/**", "1520", "182000", "640000", "0.9875"],
                                         ["cdn.example.com/**", "3", nil, nil, "1.0E-1"]])
        #expect(rows[0] == NetworkPattern(pattern: "api.example.com/v1/items/**", requests: 1520,
                                          p50Micros: 182_000, p90Micros: 640_000, successRate: 0.9875))
        #expect(rows[1].successRate == 0.1)
        #expect(rows[1].p50Micros == nil)
    }

    @Test func parsesScreensAndStripsPrefix() {
        let rows = ScreenRendering.parse([["_st_SettingsViewController", "88", "0.12", "0.004"]])
        #expect(rows[0].name == "_st_SettingsViewController")
        #expect(rows[0].displayName == "SettingsViewController")
        #expect(rows[0].count == 88)
        #expect(rows[0].slowFrameRatio == 0.12)
        #expect(rows[0].frozenFrameRatio == 0.004)
    }

    @Test func parsesCustomTraces() {
        let rows = TraceDuration.parse([["checkout_flow", "40", "1200000", "3400000"]])
        #expect(rows == [TraceDuration(name: "checkout_flow", count: 40, p50Micros: 1_200_000, p90Micros: 3_400_000)])
    }

    @Test func formatsDurations() {
        #expect(PerformanceFormat.duration(micros: 812_000) == "812 ms")
        #expect(PerformanceFormat.duration(micros: 1_730_000) == "1.73 s")
        #expect(PerformanceFormat.duration(micros: 900) == "0.9 ms")
        #expect(PerformanceFormat.duration(micros: nil) == "—")
    }

    @Test func formatsBinaryBytes() {
        #expect(PerformanceFormat.bytes(10 * 1_048_576) == "10 MiB")
        #expect(PerformanceFormat.bytes(Int64(Double(1_099_511_627_776) * 0.82)) == "839.7 GiB")
        #expect(PerformanceFormat.bytes(1_099_511_627_776) == "1 TiB")
        #expect(PerformanceFormat.bytes(1_099_511_627_776 + 13 * 1_073_741_824) == "1.01 TiB")
        #expect(PerformanceFormat.bytes(512) == "512 bytes")
    }
}
