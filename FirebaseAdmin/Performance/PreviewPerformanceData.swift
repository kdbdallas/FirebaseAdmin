#if DEBUG
import Foundation

/// BigQuery and Cloud Billing answers for `-PreviewData` (Debug builds only). Each sample project
/// shows one Performance state:
/// - `northwind-notification-token`: sandbox at ~82% of the free tier → report with the warning banner
/// - `contoso-notification-token`: no `firebase_performance` dataset → setup card
/// - `acme-shop-prod`: billed account just under the free tier → cost confirmation sheet
/// - `acme-shop-staging`: billed account with no usage → plain report
/// - `field-notes-1a2b3`: one query over the 10 GB per-query limit → blocked card
enum PreviewPerformanceData {
    static let nearLimitAccount = "01AB23-CDEF45-678901"
    static let quietAccount = "09ZY87-XWVU65-432100"
    private static let mib: Int64 = 1_048_576
    private static let gib: Int64 = 1_073_741_824

    /// Seeded month-to-date usage (see `PreviewData.container()`).
    static func ledgerEntries(now: Date) -> [UsageEntry] {
        let month = UsageLedger.monthKey(for: now)
        let tib = CostPolicy().freeTierBytes
        return [
            UsageEntry(ledgerKey: "sandbox:northwind-notification-token", monthKey: month,
                       bytesBilled: Int64(Double(tib) * 0.85), projectID: "northwind-notification-token", date: now),
            UsageEntry(ledgerKey: "billingAccounts/\(nearLimitAccount)", monthKey: month,
                       bytesBilled: tib - gib, projectID: "acme-shop-prod", date: now),
            UsageEntry(ledgerKey: "billingAccounts/09ZZ99-OVER00-000000", monthKey: month,
                       bytesBilled: tib + tib * 2 / 5, projectID: "field-notes-1a2b3", date: now),
        ]
    }

    /// nil for requests this file doesn't answer.
    static func response(for request: URLRequest) -> (status: Int, body: Data)? {
        guard let url = request.url, let host = url.host() else { return nil }
        let parts = url.pathComponents
        if host == "cloudbilling.googleapis.com" {
            let projectID = parts.dropLast().last ?? ""
            let account: String? = switch projectID {
            case "acme-shop-prod": nearLimitAccount
            case "acme-shop-staging": quietAccount
            default: nil
            }
            return json(account.map { ["billingAccountName": "billingAccounts/\($0)", "billingEnabled": true] }
                        ?? ["billingAccountName": "", "billingEnabled": false])
        }
        guard host == "bigquery.googleapis.com",
              let projectIndex = parts.firstIndex(of: "projects"), parts.indices.contains(projectIndex + 1) else { return nil }
        let projectID = parts[projectIndex + 1]
        let path = url.path()

        if path.hasSuffix("/datasets/firebase_performance/tables") {
            guard projectID != "contoso-notification-token" else {
                let message = "Not found: Dataset \(projectID):firebase_performance"
                return json(["error": ["code": 404, "message": message, "status": "NOT_FOUND"]], status: 404)
            }
            let number = PreviewData.projects.first { $0.id == projectID }?.number ?? "-"
            let tables = PreviewData.apps.filter { $0.id.contains(":\(number):") }.map {
                ["tableReference": ["projectId": projectID, "datasetId": "firebase_performance",
                                    "tableId": PerformanceQueries.tableName(for: $0)],
                 "type": "TABLE", "timePartitioning": ["type": "DAY"]]
            }
            return json(["tables": tables, "totalItems": tables.count])
        }
        if path.contains("/datasets/firebase_performance/tables/") {
            return json(["timePartitioning": ["type": "DAY"]])
        }
        guard path.hasSuffix("/queries"), request.httpMethod == "POST",
              let body = request.httpBody.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }),
              let sql = body["query"] as? String else { return nil }
        let estimate = estimateBytes(projectID: projectID, sql: sql)
        let job: [String: Any] = ["projectId": projectID, "jobId": "preview_job", "location": "US"]
        if body["dryRun"] as? Bool == true {
            return json(["jobReference": job, "totalBytesProcessed": String(estimate), "jobComplete": true])
        }
        let rows = rows(for: sql).map { row in ["f": row.map { ["v": $0 ?? NSNull()] as [String: Any] }] }
        return json(["jobReference": job, "jobComplete": true, "rows": rows,
                     "totalBytesProcessed": String(estimate),
                     "totalBytesBilled": String(CostGuard.billableBytes(estimate))])
    }

    /// The sample report shown by SwiftUI previews.
    static var report: PerformanceReport {
        PerformanceReport(appStart: AppStartDay.parse(appStartRows(days: 28, now: .now)),
                          network: NetworkPattern.parse(networkRows), screens: ScreenRendering.parse(screenRows),
                          customTraces: TraceDuration.parse(traceRows),
                          bytesProcessed: 4 * 180 * mib, bytesBilled: 4 * 180 * mib)
    }

    // MARK: - Private

    private static func estimateBytes(projectID: String, sql: String) -> Int64 {
        switch projectID {
        case "acme-shop-prod": 3 * gib + 200 * mib
        case "field-notes-1a2b3": sql.contains("NETWORK_REQUEST") ? 14_000_000_000 : 900 * mib
        default: 180 * mib
        }
    }

    private static func rows(for sql: String) -> [[String?]] {
        if sql.contains("'_app_start'") {
            let days = sql.firstMatch(of: /INTERVAL (\d+) DAY/).flatMap { Int($0.1) } ?? 28
            return appStartRows(days: days, now: .now)
        }
        if sql.contains("NETWORK_REQUEST") { return networkRows }
        if sql.contains("SCREEN_TRACE") { return screenRows }
        return traceRows
    }

    private static func appStartRows(days: Int, now: Date) -> [[String?]] {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return (0..<days).reversed().compactMap { offset -> [String?]? in
            guard let date = pacific.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let parts = pacific.dateComponents([.year, .month, .day], from: date)
            let day = String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
            let wave = 40_000 * sin(Double(offset) * 0.9) + 25_000 * cos(Double(offset) * 2.3)
            let p50 = 760_000 + Int64(wave)
            let p90 = p50 * 21 / 10 + Int64(60_000 * sin(Double(offset) * 1.7))
            return [day, String(380 + (offset * 53) % 140), String(p50), String(p90)]
        }
    }

    private static let networkRows: [[String?]] = [
        ["api.example.org/v2/members/**", "18420", "142000", "486000", "0.9931"],
        ["api.example.org/v2/news", "9310", "210000", "740000", "0.9812"],
        ["cdn.example.org/images/**", "7902", "88000", "352000", "0.9994"],
        ["api.example.org/v2/auth/token", "2115", "320000", "1240000", "0.9421"],
        ["firebaseinstallations.googleapis.com/v1/projects/**", "1208", "260000", "610000", "1.0"],
        ["api.example.org/v2/events/**", "860", "410000", "1900000", "0.8744"],
    ]

    private static let screenRows: [[String?]] = [
        ["_st_MemberDirectoryViewController", "4210", "0.034", "0.0004"],
        ["_st_NewsFeedViewController", "3880", "0.071", "0.0021"],
        ["_st_EventDetailViewController", "1120", "0.022", "0.0"],
        ["_st_SettingsViewController", "640", "0.012", nil],
    ]

    private static let traceRows: [[String?]] = [
        ["image_decode", "12480", "18000", "64000"],
        ["load_member_directory", "4150", "640000", "1820000"],
        ["sync_saved_articles", "2904", "1150000", "3400000"],
    ]

    private static func json(_ object: Any, status: Int = 200) -> (status: Int, body: Data) {
        (status, (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
    }
}
#endif
