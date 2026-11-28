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
    /// Raw response bodies are written to `<outputDirectory>/<projectID>/<checkID>.json`, so
    /// running diagnostics for several projects never overwrites another project's files.
    let outputDirectory: URL

    private struct Failure: Error { let message: String }

    /// A project ID becomes a directory name, so only plain ID characters are accepted.
    static func isSafeDirectoryName(_ id: String) -> Bool {
        !id.isEmpty && id != "." && id != ".."
            && id.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0)) || "._-".unicodeScalars.contains($0)) }
    }

    func run(project: FirebaseProject) async -> [DiagnosticCheck] {
        guard Self.isSafeDirectoryName(project.id) else {
            return [DiagnosticCheck(id: "project", title: "Project ID", outcome: .failed("Invalid project ID; nothing was run or saved."))]
        }
        let scoped = DiagnosticsRunner(makeClient: makeClient,
                                       outputDirectory: outputDirectory.appendingPathComponent(project.id, isDirectory: true))
        return await scoped.perform(project: project)
    }

    private func perform(project: FirebaseProject) async -> [DiagnosticCheck] {
        var checks: [DiagnosticCheck] = []
        let client = makeClient([:])
        let projectID = project.id

        var apps: [ProjectApp] = []
        checks.append(await check("management", "Firebase Management") {
            var note = ""
            for platform in [AppPlatform.ios, .android] {
                let path = platform == .ios ? "iosApps" : "androidApps"
                let data = try await client.data(APIRequest(
                    api: .firebaseManagement,
                    url: URL(string: "https://firebase.googleapis.com/v1beta1/projects/\(projectID)/\(path)")!,
                    targetProjectID: projectID))
                note += save("management-\(path)", data)
                apps += try Self.decodeApps(data, platform: platform)
            }
            apps.sort {
                if $0.platform != $1.platform { return $0.platform == .ios }
                return $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
            }
            return "\(apps.count) app(s)" + note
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
            return "runReport OK for property \(link.propertyID)" + save("analytics", data)
        })

        let targetClient = makeClient([.crashlytics: .targetProject])
        for (id, title, crashClient) in [
            ("crashlytics-default", "Crashlytics (default quota)", client),
            ("crashlytics-targetProject", "Crashlytics (target project quota)", targetClient),
        ] {
            checks.append(await check(id, title) {
                guard let app = apps.first else { throw Failure(message: "No apps in this project") }
                guard let url = URL(string: "https://firebasecrashlytics.googleapis.com/v1alpha/projects/\(project.number)/apps/\(app.id)/reports/topIssues?page_size=1") else {
                    throw Failure(message: "Invalid Crashlytics URL for app \(app.id)")
                }
                let data = try await crashClient.data(APIRequest(api: .crashlytics, url: url, targetProjectID: projectID))
                var summary = "topIssues OK" + Self.keysSummary(data) + save(id, data)
                if id == "crashlytics-default" {
                    summary += await extraCrashlytics(client: crashClient, project: project, app: app, topIssues: data)
                }
                return summary
            })
        }

        checks.append(await check("fcm", "Cloud Messaging") {
            // validate_only must stay true: diagnostics never sends a real message.
            let body = Data(#"{"validate_only":true,"message":{"topic":"diagnostics","notification":{"title":"Diagnostics"}}}"#.utf8)
            let data = try await client.data(APIRequest(
                api: .fcm, method: "POST",
                url: URL(string: "https://fcm.googleapis.com/v1/projects/\(projectID)/messages:send")!,
                body: body, targetProjectID: projectID))
            return "validate_only send OK" + save("fcm", data)
        })

        checks.append(await check("billing", "Cloud Billing") {
            struct Info: Decodable { var billingAccountName: String?; var billingEnabled: Bool? }
            let data = try await client.data(APIRequest(
                api: .cloudBilling,
                url: URL(string: "https://cloudbilling.googleapis.com/v1/projects/\(projectID)/billingInfo")!,
                targetProjectID: projectID))
            let note = save("billing", data)
            let info = try JSONDecoder.google.decode(Info.self, from: data)
            guard info.billingEnabled == true else { return "Billing not enabled" + note }
            return "Billing enabled (\(info.billingAccountName ?? "unknown account"))" + note
        })

        checks.append(await check("remote-config", "Remote Config") {
            // A read only: diagnostics never publishes a template.
            let response: APIResponse
            do {
                response = try await client.response(APIRequest(
                    api: .remoteConfig, url: RemoteConfigService.url(projectID: projectID),
                    targetProjectID: projectID, headers: ["Accept-Encoding": "gzip"]))
            } catch let GoogleAPIError.notFound(message) {
                // No template yet: access works, the project just has no parameters.
                return "0 parameter(s)" + save("remote-config", Self.errorJSON(message))
            }
            let note = save("remote-config", response.data)
            let template = try RemoteConfigTemplate(raw: JSONValue.parse(response.data), etag: response.etag)
            return "\(template.parameters.count) parameter(s)" + note
        })

        checks.append(await check("bigquery", "BigQuery performance export") {
            try await bigQuery(client: client, projectID: projectID)
        })
        return checks
    }

    // MARK: - Private

    private static let crashlyticsBase = "https://firebasecrashlytics.googleapis.com/v1alpha"

    /// Best-effort extra Crashlytics requests; each saves its raw body (or an error JSON) and never throws.
    private func extraCrashlytics(client: GoogleAPIClient, project: FirebaseProject, app: ProjectApp, topIssues: Data) async -> String {
        let parent = "\(Self.crashlyticsBase)/projects/\(project.number)/apps/\(app.id)"
        let end = Date()
        let formatter = ISO8601DateFormatter()
        let interval = "filter.interval.start_time=\(formatter.string(from: end.addingTimeInterval(-7 * 86_400)))"
            + "&filter.interval.end_time=\(formatter.string(from: end))"
        let devices = app.platform == .ios ? "topAppleDevices" : "topAndroidDevices"

        /// Returns true when the request succeeded.
        func fetch(_ label: String, _ file: String, _ url: String, _ summary: inout String) async -> Bool {
            do {
                // Resource names come from the server; never trap on a malformed one.
                guard let parsed = URL(string: url) else { throw Failure(message: "Invalid URL: \(url)") }
                let data = try await client.data(APIRequest(
                    api: .crashlytics, url: parsed, targetProjectID: project.id))
                summary += "; \(label) OK" + save(file, data)
                return true
            } catch {
                let message = Self.describe(error)
                summary += "; \(label) failed: \(message)" + save(file, Self.errorJSON(message))
                return false
            }
        }

        var summary = ""
        _ = await fetch("topVersions", "crashlytics-topVersions", "\(parent)/reports/topVersions?page_size=5&\(interval)", &summary)
        _ = await fetch("topOperatingSystems", "crashlytics-topOperatingSystems", "\(parent)/reports/topOperatingSystems?page_size=5&\(interval)", &summary)
        _ = await fetch(devices, "crashlytics-topDevices", "\(parent)/reports/\(devices)?page_size=5&\(interval)", &summary)

        struct TopIssues: Decodable {
            struct Group: Decodable { struct Issue: Decodable { var id: String?; var name: String?; var sampleEvent: String? }; var issue: Issue? }
            var groups: [Group]?
        }
        guard let issue = (try? JSONDecoder().decode(TopIssues.self, from: topIssues))?.groups?.first?.issue,
              let issueID = issue.id else { return summary }
        let issueURL = issue.name.map { "\(Self.crashlyticsBase)/\($0)" } ?? "\(parent)/issues/\(issueID)"
        _ = await fetch("issue", "crashlytics-issue", issueURL, &summary)
        let eventsOK = await fetch("events", "crashlytics-events",
                                   "\(parent)/events?filter.issue.id=\(issueID)&page_size=3&\(interval)", &summary)
        if !eventsOK, let sample = issue.sampleEvent {
            _ = await fetch("sampleEvent", "crashlytics-sampleEvent", "\(Self.crashlyticsBase)/\(sample)", &summary)
        }
        return summary
    }

    private func bigQuery(client: GoogleAPIClient, projectID: String) async throws -> String {
        let base = "https://bigquery.googleapis.com/bigquery/v2/projects/\(projectID)/datasets/firebase_performance/tables"
        let list: Data
        do {
            list = try await client.data(APIRequest(api: .bigQuery, url: URL(string: base)!, targetProjectID: projectID))
        } catch let GoogleAPIError.notFound(message) {
            // The client only surfaces the parsed error message, so that is what we can save.
            return "Performance export not enabled" + save("bigquery", Self.errorJSON(message))
        }
        struct Tables: Decodable {
            struct Table: Decodable { struct Ref: Decodable { var tableId: String }; var tableReference: Ref }
            var tables: [Table]?
        }
        let tables = try JSONDecoder.google.decode(Tables.self, from: list)
        guard let first = tables.tables?.first?.tableReference.tableId else {
            return "Dataset exists but has no tables" + save("bigquery", list)
        }
        let detail = try await client.data(APIRequest(
            api: .bigQuery, url: URL(string: "\(base)/\(first)")!, targetProjectID: projectID))
        let note = save("bigquery", detail)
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
        return "Table \(first); partitioning: \(partitioning); fields: \(fields)" + note
    }

    private func check(_ id: String, _ title: String, _ work: () async throws -> String) async -> DiagnosticCheck {
        do {
            return DiagnosticCheck(id: id, title: title, outcome: .passed(try await work()))
        } catch {
            let message = Self.describe(error)
            let note = save(id, Self.errorJSON(message))
            return DiagnosticCheck(id: id, title: title, outcome: .failed(message + note))
        }
    }

    /// Writes the body and returns "" on success or a " (save failed: ...)" note for the summary.
    private func save(_ name: String, _ data: Data) -> String {
        do {
            try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
            try data.write(to: outputDirectory.appendingPathComponent("\(name).json"), options: .atomic)
            return ""
        } catch {
            return " (save failed: \(error.localizedDescription))"
        }
    }

    private static func errorJSON(_ message: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["error": message])) ?? Data("{}".utf8)
    }

    private static func decodeApps(_ data: Data, platform: AppPlatform) throws -> [ProjectApp] {
        struct Response: Decodable {
            struct App: Decodable { var appId: String; var displayName: String?; var bundleId: String?; var packageName: String? }
            var apps: [App]?
        }
        let response: Response
        do { response = try JSONDecoder.google.decode(Response.self, from: data) } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
        return (response.apps ?? []).map {
            let identifier = (platform == .ios ? $0.bundleId : $0.packageName) ?? ""
            let name = ($0.displayName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return ProjectApp(id: $0.appId, displayName: name.isEmpty ? identifier : name,
                              identifier: identifier, platform: platform)
        }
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
        case let GoogleAPIError.analyticsPropertyAccess(propertyID, message):
            "No Google Analytics access to property \(propertyID): \(message)"
        case let GoogleAPIError.missingScope(message): "Missing sign-in permission: \(message)"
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
