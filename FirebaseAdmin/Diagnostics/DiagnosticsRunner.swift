import Foundation

struct DiagnosticCheck: Identifiable, Sendable {
    enum Outcome: Sendable, Equatable {
        case pending
        case passed(String)
        case failed(String)
    }

    let id: String
    let title: String
    var outcome: Outcome
}

/// Exercises each Google API with the signed-in account's token so we can see which ones accept our OAuth client.
struct DiagnosticsRunner: Sendable {
    /// Builds a client for the active account; `overrides` are layered over the app's configured quota modes.
    let makeClient: @Sendable (_ overrides: [GoogleAPI: QuotaMode]) -> GoogleAPIClient
    /// Raw response bodies are written here as `<checkID>.json`.
    let outputDirectory: URL

    private struct Failure: Error { let message: String }

    func run(project: FirebaseProject) async -> [DiagnosticCheck] {
        var checks: [DiagnosticCheck] = []
        let client = makeClient([:])
        let projectID = project.id

        var apps: [ProjectApp] = []
        checks.append(await check("management", "Firebase Management") {
            apps = try await FirebaseManagementService(client: client).listApps(projectID: projectID)
            let listing = apps.map { ["appId": $0.id, "identifier": $0.identifier, "platform": $0.platform.rawValue] }
            save("management", try JSONSerialization.data(withJSONObject: listing, options: [.sortedKeys]))
            return "\(apps.count) app(s)"
        })

        checks.append(await check("analytics", "Analytics Data") {
            guard let link = try await FirebaseManagementService(client: client).analyticsLink(projectID: projectID) else {
                throw Failure(message: "No linked Analytics property")
            }
            let body = Data(#"{"dateRanges":[{"startDate":"7daysAgo","endDate":"yesterday"}],"metrics":[{"name":"activeUsers"}]}"#.utf8)
            let data = try await client.data(APIRequest(
                api: .analyticsData, method: "POST",
                url: URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/\(link.propertyID):runReport")!,
                body: body, targetProjectID: projectID))
            save("analytics", data)
            return "runReport OK for property \(link.propertyID)"
        })

        let targetClient = makeClient([.crashlytics: .targetProject])
        for (id, title, crashClient) in [
            ("crashlytics-default", "Crashlytics (default quota)", client),
            ("crashlytics-targetProject", "Crashlytics (target project quota)", targetClient),
        ] {
            checks.append(await check(id, title) {
                guard let app = apps.first else { throw Failure(message: "No apps in this project") }
                let url = URL(string: "https://firebasecrashlytics.googleapis.com/v1alpha/projects/\(project.number)/apps/\(app.id)/reports/topIssues?page_size=1")!
                let data = try await crashClient.data(APIRequest(api: .crashlytics, url: url, targetProjectID: projectID))
                save(id, data)
                return "topIssues OK" + Self.keysSummary(data)
            })
        }

        checks.append(await check("fcm", "Cloud Messaging") {
            // validate_only must stay true: diagnostics never sends a real message.
            let body = Data(#"{"validate_only":true,"message":{"topic":"diagnostics","notification":{"title":"Diagnostics"}}}"#.utf8)
            let data = try await client.data(APIRequest(
                api: .fcm, method: "POST",
                url: URL(string: "https://fcm.googleapis.com/v1/projects/\(projectID)/messages:send")!,
                body: body, targetProjectID: projectID))
            save("fcm", data)
            return "validate_only send OK"
        })

        checks.append(await check("billing", "Cloud Billing") {
            let status = await BillingService(client: client).status(projectID: projectID)
            save("billing", Data("{\"status\":\"\(status)\"}".utf8))
            switch status {
            case let .billed(accountID): return "Billing enabled (\(accountID))"
            case .noBilling: return "Billing not enabled"
            case .unknown: throw Failure(message: "Billing status unknown (lookup failed)")
            }
        })

        checks.append(await check("bigquery", "BigQuery performance export") {
            try await bigQuery(client: client, projectID: projectID)
        })
        return checks
    }

    // MARK: - Private

    private func bigQuery(client: GoogleAPIClient, projectID: String) async throws -> String {
        let base = "https://bigquery.googleapis.com/bigquery/v2/projects/\(projectID)/datasets/firebase_performance/tables"
        let list: Data
        do {
            list = try await client.data(APIRequest(api: .bigQuery, url: URL(string: base)!, targetProjectID: projectID))
        } catch GoogleAPIError.notFound {
            return "Performance export not enabled"
        }
        struct Tables: Decodable {
            struct Table: Decodable { struct Ref: Decodable { var tableId: String }; var tableReference: Ref }
            var tables: [Table]?
        }
        let tables = try JSONDecoder.google.decode(Tables.self, from: list)
        guard let first = tables.tables?.first?.tableReference.tableId else {
            save("bigquery", list)
            return "Dataset exists but has no tables"
        }
        let detail = try await client.data(APIRequest(
            api: .bigQuery, url: URL(string: "\(base)/\(first)")!, targetProjectID: projectID))
        save("bigquery", detail)
        struct Detail: Decodable {
            struct Partitioning: Decodable { var type: String?; var field: String? }
            struct Schema: Decodable { struct Field: Decodable { var name: String }; var fields: [Field]? }
            var timePartitioning: Partitioning?
            var schema: Schema?
        }
        let table = try JSONDecoder.google.decode(Detail.self, from: detail)
        let partitioning = table.timePartitioning
            .map { "\($0.type ?? "?") on \($0.field ?? "ingestion time")" } ?? "none"
        let fields = (table.schema?.fields ?? []).map(\.name).joined(separator: ", ")
        return "Table \(first); partitioning: \(partitioning); fields: \(fields)"
    }

    private func check(_ id: String, _ title: String, _ work: () async throws -> String) async -> DiagnosticCheck {
        do {
            return DiagnosticCheck(id: id, title: title, outcome: .passed(try await work()))
        } catch {
            let message = Self.describe(error)
            save(id, Data((try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data()))
            return DiagnosticCheck(id: id, title: title, outcome: .failed(message))
        }
    }

    private func save(_ id: String, _ data: Data) {
        let fm = FileManager.default
        try? fm.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try? data.write(to: outputDirectory.appendingPathComponent("\(id).json"), options: .atomic)
    }

    private static func keysSummary(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any], !object.isEmpty else { return "" }
        return " (keys: \(object.keys.sorted().joined(separator: ", ")))"
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case let failure as Failure: failure.message
        case let GoogleAPIError.serviceDisabled(service, url):
            "API disabled: \(service.isEmpty ? "unknown service" : service)" + (url.map { " (\($0.absoluteString))" } ?? "")
        case let GoogleAPIError.permissionDenied(message): "Permission denied: \(message)"
        case GoogleAPIError.unauthenticated: "Not authenticated"
        case let GoogleAPIError.notFound(message): "Not found: \(message)"
        case let GoogleAPIError.quotaExceeded(message): "Quota exceeded: \(message)"
        case let GoogleAPIError.invalidArgument(message): "Invalid argument: \(message)"
        case let GoogleAPIError.server(status, message): "HTTP \(status): \(message)"
        case let GoogleAPIError.network(message): "Network error: \(message)"
        case let GoogleAPIError.decoding(message): "Decoding error: \(message)"
        default: String(describing: error)
        }
    }
}
