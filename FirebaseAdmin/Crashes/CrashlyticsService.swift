import Foundation

/// Reads Crashlytics through the v1alpha REST API (default quota mode; resource names use the project number).
struct CrashlyticsService: Sendable {
    static let base = "https://firebasecrashlytics.googleapis.com/v1alpha"

    let client: GoogleAPIClient

    // MARK: - URLs

    private static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// Everything else is escaped: filter names can hold spaces, parentheses, `+`, `&` or `#`.
    private static let unescaped = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func query(range: DateRangeOption, now: Date, pageSize: Int, filters: CrashFilters,
                              extra: [String] = []) -> String {
        let interval = range.interval(now: now)
        let selected = CrashFilterRow.allCases.flatMap { row in
            (filters[row]?.apiValues ?? []).map {
                "\(row.parameter)=\($0.addingPercentEncoding(withAllowedCharacters: unescaped) ?? "")"
            }
        }
        return (extra + selected + [
            "filter.interval.start_time=\(timestamp(interval.start))",
            "filter.interval.end_time=\(timestamp(interval.end))",
            "page_size=\(pageSize)",
        ]).joined(separator: "&")
    }

    static func reportURL(projectNumber: String, appID: String, report: CrashReport,
                          range: DateRangeOption, now: Date, pageSize: Int = 25, issueID: String? = nil,
                          filters: CrashFilters = CrashFilters()) -> URL {
        URL(string: "\(base)/projects/\(projectNumber)/apps/\(appID)/reports/\(report.rawValue)?"
            + query(range: range, now: now, pageSize: pageSize, filters: filters,
                    extra: issueID.map { ["filter.issue.id=\($0)"] } ?? []))!
    }

    static func eventsURL(projectNumber: String, appID: String, issueID: String,
                          range: DateRangeOption, now: Date, pageSize: Int = 3,
                          filters: CrashFilters = CrashFilters()) -> URL {
        URL(string: "\(base)/projects/\(projectNumber)/apps/\(appID)/events?"
            + query(range: range, now: now, pageSize: pageSize, filters: filters,
                    extra: ["filter.issue.id=\(issueID)"]))!
    }

    static func issueURL(projectNumber: String, appID: String, issueID: String) -> URL {
        URL(string: "\(base)/projects/\(projectNumber)/apps/\(appID)/issues/\(issueID)")!
    }

    /// Android apps report devices under `topAndroidDevices`, everything else under `topAppleDevices`.
    static func deviceReport(for platform: AppPlatform) -> CrashReport {
        platform == .android ? .topAndroidDevices : .topAppleDevices
    }

    // MARK: - Requests

    private func fetch(_ url: URL) async throws -> Data {
        try await client.data(APIRequest(api: .crashlytics, url: url))
    }

    func summary(projectNumber: String, app: ProjectApp, range: DateRangeOption, now: Date = .now) async throws -> CrashSummary {
        let deviceReport = Self.deviceReport(for: app.platform)
        async let issues = topIssuesReport(projectNumber: projectNumber, appID: app.id, range: range, now: now)
        // The strip is supplementary: a failed breakdown must not hide the issue list.
        async let versions = try? breakdown(.topVersions, projectNumber: projectNumber, appID: app.id, range: range, now: now)
        async let devices = try? breakdown(deviceReport, projectNumber: projectNumber, appID: app.id, range: range, now: now)
        let report = try await issues
        return await CrashSummary(issues: report.issues, versions: versions ?? [], devices: devices ?? [],
                                  crashFreeUsers: report.crashFreeUsers)
    }

    struct TopIssuesReport: Sendable { var issues: [CrashIssue]; var crashFreeUsers: Double? }

    func topIssuesReport(projectNumber: String, appID: String, range: DateRangeOption, now: Date = .now,
                         filters: CrashFilters = CrashFilters()) async throws -> TopIssuesReport {
        let url = Self.reportURL(projectNumber: projectNumber, appID: appID, report: .topIssues, range: range, now: now,
                                 filters: filters)
        let data = try await fetch(url)
        return TopIssuesReport(issues: try Self.parseIssues(data), crashFreeUsers: try Self.parseCrashFreeUsers(data))
    }

    func topIssues(projectNumber: String, appID: String, range: DateRangeOption, now: Date = .now) async throws -> [CrashIssue] {
        try await topIssuesReport(projectNumber: projectNumber, appID: appID, range: range, now: now).issues
    }

    /// Versions the issue was seen in, from `topVersions` filtered to the issue.
    func issueVersions(projectNumber: String, appID: String, issueID: String, range: DateRangeOption,
                       now: Date = .now, filters: CrashFilters = CrashFilters()) async throws -> [NamedCount] {
        let url = Self.reportURL(projectNumber: projectNumber, appID: appID, report: .topVersions, range: range,
                                 now: now, pageSize: 5, issueID: issueID, filters: filters)
        return try Self.parseBreakdown(try await fetch(url))
    }

    func breakdown(_ report: CrashReport, projectNumber: String, appID: String,
                   range: DateRangeOption, now: Date = .now) async throws -> [NamedCount] {
        let url = Self.reportURL(projectNumber: projectNumber, appID: appID, report: report, range: range, now: now, pageSize: 5)
        return try Self.parseBreakdown(try await fetch(url))
    }

    /// One filter row's values, counted with the other rows' selections applied but not its own.
    func filterOptions(_ row: CrashFilterRow, projectNumber: String, app: ProjectApp, range: DateRangeOption,
                       filters: CrashFilters, now: Date = .now) async throws -> [CrashFilterOption] {
        let report: CrashReport = switch row {
        case .versions: .topVersions
        case .devices: Self.deviceReport(for: app.platform)
        case .operatingSystems: .topOperatingSystems
        }
        let url = Self.reportURL(projectNumber: projectNumber, appID: app.id, report: report, range: range, now: now,
                                 pageSize: 100, filters: filters.removing(row))
        return try Self.parseOptions(try await fetch(url))
    }

    func issue(projectNumber: String, appID: String, issueID: String) async throws -> CrashIssue {
        try Self.parseIssue(try await fetch(Self.issueURL(projectNumber: projectNumber, appID: appID, issueID: issueID)))
    }

    /// The newest event of an issue in the range, or the issue's sample event when the list is empty
    /// or fails. Under a filter the sample event is never used, since it may not match.
    func latestEvent(projectNumber: String, appID: String, issueID: String, sampleEvent: String? = nil,
                     range: DateRangeOption, now: Date = .now,
                     filters: CrashFilters = CrashFilters()) async throws -> CrashEvent? {
        do {
            let url = Self.eventsURL(projectNumber: projectNumber, appID: appID, issueID: issueID, range: range, now: now,
                                     filters: filters)
            let events = try Self.parseEvents(try await fetch(url))
            if let latest = events.max(by: { ($0.eventTime ?? .distantPast) < ($1.eventTime ?? .distantPast) }) {
                return latest
            }
        } catch where sampleEvent == nil || !filters.isEmpty || error is CancellationError {
            throw error
        } catch {}
        guard filters.isEmpty, let sampleEvent, let url = URL(string: "\(Self.base)/\(sampleEvent)") else { return nil }
        return Self.parseEvent(try Self.decode(Event.self, try await fetch(url)))
    }

    // MARK: - Decoding (lenient: every field optional)

    /// Counts arrive as JSON strings ("eventsCount": "1"); accept numbers too.
    struct Count: Decodable, Sendable {
        let value: Int
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let int = try? c.decode(Int.self) { value = int }
            else if let string = try? c.decode(String.self) { value = Int(string) ?? 0 }
            else if let double = try? c.decode(Double.self) { value = Int(double) }
            else { value = 0 }
        }
    }

    struct Metrics: Decodable, Sendable {
        var crashFreeUsersPercentage: Double?
        var eventsCount: Count?
        var impactedUsersCount: Count?
    }

    struct IssueDTO: Decodable, Sendable {
        var id: String?
        var title: String?
        var subtitle: String?
        var errorType: String?
        var firstSeenVersion: String?
        var lastSeenVersion: String?
        var sampleEvent: String?
    }

    struct Group: Decodable, Sendable {
        struct Version: Decodable, Sendable { var displayName: String?; var displayVersion: String? }
        struct OS: Decodable, Sendable { var displayName: String? }
        struct Device: Decodable, Sendable { var displayName: String?; var marketingName: String?; var model: String? }
        struct Subgroup: Decodable, Sendable { var metrics: [Metrics]?; var device: Device? }
        var metrics: [Metrics]?
        var issue: IssueDTO?
        var version: Version?
        var operatingSystem: OS?
        var subgroups: [Subgroup]?
    }

    struct Report: Decodable, Sendable {
        var groups: [Group]?
    }

    struct Frame: Decodable, Sendable {
        var symbol: String?
        var file: String?
        var line: String?
        var library: String?
        var address: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            symbol = try? c.decode(String.self, forKey: .symbol)
            file = try? c.decode(String.self, forKey: .file)
            library = try? c.decode(String.self, forKey: .library)
            address = try? c.decode(String.self, forKey: .address)
            // `line` is a string in the live responses; tolerate a number.
            line = (try? c.decode(String.self, forKey: .line)) ?? (try? c.decode(Int.self, forKey: .line)).map(String.init)
        }
        enum Keys: String, CodingKey { case symbol, file, line, library, address }
    }

    struct Thread: Decodable, Sendable {
        var crashed: Bool?
        var name: String?
        var title: String?
        var frames: [Frame]?
    }

    struct ExceptionDTO: Decodable, Sendable {
        var type: String?
        var exceptionMessage: String?
        var frames: [Frame]?
    }

    struct Event: Decodable, Sendable {
        struct Device: Decodable, Sendable { var displayName: String?; var marketingName: String?; var model: String? }
        struct OS: Decodable, Sendable { var displayName: String?; var displayVersion: String? }
        struct Version: Decodable, Sendable { var displayName: String?; var displayVersion: String? }
        var eventTime: String?
        var device: Device?
        var operatingSystem: OS?
        var version: Version?
        var threads: [Thread]?
        var exceptions: [ExceptionDTO]?
    }

    private struct EventList: Decodable { var events: [Event]? }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder.google.decode(type, from: data) } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }

    /// A report with no data has no `groups` key, which is an empty list rather than an error.
    static func parseIssues(_ data: Data) throws -> [CrashIssue] {
        try decode(Report.self, data).groups?.compactMap { group in
            guard let dto = group.issue else { return nil }
            let metrics = group.metrics?.first
            return map(dto, events: metrics?.eventsCount?.value ?? 0, users: metrics?.impactedUsersCount?.value ?? 0)
        } ?? []
    }

    /// App-wide crash-free users for the interval (already 0 to 100), from the first group's metrics; nil when absent.
    static func parseCrashFreeUsers(_ data: Data) throws -> Double? {
        try decode(Report.self, data).groups?.first?.metrics?.first?.crashFreeUsersPercentage
    }

    /// An issue resource has no metrics, so its counts are 0; combine it with the list row for numbers.
    static func parseIssue(_ data: Data) throws -> CrashIssue {
        map(try decode(IssueDTO.self, data), events: 0, users: 0)
    }

    private static func map(_ dto: IssueDTO, events: Int, users: Int) -> CrashIssue {
        CrashIssue(id: dto.id ?? "", title: dto.title ?? "Untitled issue", subtitle: dto.subtitle,
                   errorType: dto.errorType.flatMap(CrashIssue.ErrorType.init(rawValue:)) ?? .unknown,
                   eventsCount: events, impactedUsers: users,
                   firstSeenVersion: dto.firstSeenVersion, lastSeenVersion: dto.lastSeenVersion,
                   sampleEvent: dto.sampleEvent)
    }

    /// Versions and operating systems are one row per group; devices live in each group's `subgroups`.
    static func parseBreakdown(_ data: Data) throws -> [NamedCount] {
        var order: [String] = []
        var totals: [String: Int] = [:]
        func add(_ name: String?, _ metrics: [Metrics]?) {
            guard let name, !name.isEmpty else { return }
            if totals[name] == nil { order.append(name) }
            totals[name, default: 0] += metrics?.first?.eventsCount?.value ?? 0
        }
        for group in try decode(Report.self, data).groups ?? [] {
            if let subgroups = group.subgroups {
                for sub in subgroups { add(sub.device?.marketingName ?? sub.device?.displayName ?? sub.device?.model, sub.metrics) }
            } else {
                add(group.version?.displayName ?? group.operatingSystem?.displayName, group.metrics)
            }
        }
        return order.map { NamedCount(name: $0, count: totals[$0] ?? 0) }.sorted { $0.count > $1.count }
    }

    /// Like `parseBreakdown`, keeping the names to filter on. Devices are totalled by marketing
    /// name; a value with no name to filter on is left out.
    static func parseOptions(_ data: Data) throws -> [CrashFilterOption] {
        var order: [String] = []
        var totals: [String: Int] = [:]
        var apiValues: [String: Set<String>] = [:]
        func add(_ label: String?, _ apiValue: String?, _ metrics: [Metrics]?) {
            guard let label, !label.isEmpty else { return }
            if totals[label] == nil { order.append(label) }
            totals[label, default: 0] += metrics?.first?.eventsCount?.value ?? 0
            if let apiValue, !apiValue.isEmpty { apiValues[label, default: []].insert(apiValue) }
        }
        for group in try decode(Report.self, data).groups ?? [] {
            if let subgroups = group.subgroups {
                for sub in subgroups {
                    add(sub.device?.marketingName ?? sub.device?.displayName ?? sub.device?.model,
                        sub.device?.displayName, sub.metrics)
                }
            } else {
                let name = group.version?.displayName ?? group.operatingSystem?.displayName
                add(name, name, group.metrics)
            }
        }
        return order.compactMap { label -> CrashFilterOption? in
            guard let values = apiValues[label] else { return nil }
            return CrashFilterOption(value: CrashFilterValue(label: label, apiValues: values.sorted()),
                                     count: totals[label] ?? 0)
        }
        .sorted { ($0.count ?? 0) > ($1.count ?? 0) }
    }

    static func parseEvents(_ data: Data) throws -> [CrashEvent] {
        try decode(EventList.self, data).events?.map(parseEvent) ?? []
    }

    static func parseEvent(_ event: Event) -> CrashEvent {
        CrashEvent(eventTime: event.eventTime.flatMap { ISO8601DateFormatter().date(from: $0) },
                   appVersion: event.version?.displayName ?? event.version?.displayVersion,
                   device: event.device?.marketingName ?? event.device?.displayName ?? event.device?.model,
                   osVersion: event.operatingSystem?.displayName ?? event.operatingSystem?.displayVersion,
                   stackTrace: stackTrace(event))
    }

    /// Crashed thread first, then the others (and Android-style exceptions); frames are
    /// `"<symbol> — <file>:<line>"`, falling back to the library for frames without source info.
    static func stackTrace(_ event: Event) -> String {
        var sections: [(header: String, frames: [Frame])] = []
        let threads = event.threads ?? []
        for thread in threads.filter({ $0.crashed == true }) + threads.filter({ $0.crashed != true }) {
            let name = thread.title ?? thread.name ?? "Thread"
            sections.append((thread.crashed == true && !name.hasPrefix("Crashed") ? "Crashed: \(name)" : name, thread.frames ?? []))
        }
        for exception in event.exceptions ?? [] {
            let header = [exception.type, exception.exceptionMessage].compactMap { $0 }.joined(separator: ": ")
            sections.append((header.isEmpty ? "Exception" : header, exception.frames ?? []))
        }
        return sections.filter { !$0.frames.isEmpty }.map { section in
            ([section.header] + section.frames.map(line)).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static func line(_ frame: Frame) -> String {
        let symbol = frame.symbol ?? frame.address.map { "0x" + String((Int($0) ?? 0), radix: 16) } ?? "?"
        if let file = frame.file {
            return "\(symbol) — \(file)" + (frame.line.map { ":\($0)" } ?? "")
        }
        return frame.library.map { "\(symbol) — \($0)" } ?? symbol
    }
}
