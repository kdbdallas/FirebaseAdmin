import Foundation

/// A decoded `runReport` response. GA4 omits `rows` when there is no data, which is not an error.
struct RunReportResponse: Decodable, Sendable {
    struct Value: Decodable, Sendable { let value: String? }
    struct Row: Decodable, Sendable {
        var dimensionValues: [Value]?
        var metricValues: [Value]?

        var dimensions: [String] { (dimensionValues ?? []).map { $0.value ?? "" } }
        var metrics: [Double] { (metricValues ?? []).map { Double($0.value ?? "") ?? 0 } }
    }

    var rows: [Row]?
    var propertyQuota: PropertyQuota?

    static func decode(_ data: Data) throws -> RunReportResponse {
        do {
            return try JSONDecoder.google.decode(RunReportResponse.self, from: data)
        } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }
}

/// Loads the Analytics overview with the Google Analytics Data API.
struct AnalyticsService: Sendable {
    let client: GoogleAPIClient

    init(client: GoogleAPIClient) {
        self.client = client
    }

    static let kpiMetrics = ["activeUsers", "newUsers", "sessions", "userEngagementDuration", "eventCount"]

    func overview(propertyID: String, range: DateRangeOption, streamID: String?,
                  projectID: String? = nil) async throws -> AnalyticsOverview {
        async let kpiData = run(Self.kpiRequest(range: range, streamID: streamID), propertyID, projectID)
        async let dailyData = run(Self.dailyRequest(range: range, streamID: streamID), propertyID, projectID)
        async let eventData = run(Self.eventsRequest(range: range, streamID: streamID), propertyID, projectID)
        async let platformData = run(Self.platformsRequest(range: range, streamID: streamID), propertyID, projectID)
        async let versionData = run(Self.versionsRequest(range: range, streamID: streamID), propertyID, projectID)
        async let countryData = run(Self.countriesRequest(range: range, streamID: streamID), propertyID, projectID)
        let responses = try await [kpiData, dailyData, eventData, platformData, versionData, countryData]
            .map(RunReportResponse.decode)
        let lowest = responses.compactMap(\.propertyQuota)
            .min { ($0.lowestRemainingFraction ?? 1) < ($1.lowestRemainingFraction ?? 1) }
        return AnalyticsOverview(
            kpis: Self.kpis(from: responses[0]),
            dailyActiveUsers: Self.dailyPoints(from: responses[1]),
            topEvents: Self.namedCounts(from: responses[2]),
            platforms: Self.namedCounts(from: responses[3]),
            appVersions: Self.namedCounts(from: responses[4]),
            countries: Self.namedCounts(from: responses[5]),
            quota: lowest)
    }

    private func run(_ request: RunReportRequest, _ propertyID: String, _ projectID: String?) async throws -> Data {
        guard let url = URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/\(propertyID):runReport") else {
            throw GoogleAPIError.decoding("Invalid property ID \(propertyID)")
        }
        do {
            return try await client.data(APIRequest(api: .analyticsData, method: "POST", url: url,
                                                    body: try request.encoded(), targetProjectID: projectID))
        } catch GoogleAPIError.permissionDenied(let message) {
            throw GoogleAPIError.analyticsPropertyAccess(propertyID: propertyID, message: message)
        }
    }

    // MARK: - Requests

    static func kpiRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        let current = range.analyticsCurrent
        let previous = range.analyticsPrevious
        return RunReportRequest(
            dateRanges: [.init(startDate: current.start, endDate: current.end),
                         .init(startDate: previous.start, endDate: previous.end)],
            metrics: kpiMetrics.map { .init(name: $0) },
            dimensionFilter: streamID.map(RunReportRequest.DimensionFilter.stream))
    }

    static func dailyRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        report(range, streamID, dimension: "date", metric: "activeUsers", orderBys: [.dimension("date")])
    }

    static func eventsRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        report(range, streamID, dimension: "eventName", metric: "eventCount",
               orderBys: [.metricDescending("eventCount")], limit: 10)
    }

    static func platformsRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        report(range, streamID, dimension: "platform", metric: "activeUsers",
               orderBys: [.metricDescending("activeUsers")])
    }

    static func versionsRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        report(range, streamID, dimension: "appVersion", metric: "activeUsers",
               orderBys: [.metricDescending("activeUsers")], limit: 10)
    }

    static func countriesRequest(range: DateRangeOption, streamID: String?) -> RunReportRequest {
        report(range, streamID, dimension: "country", metric: "activeUsers",
               orderBys: [.metricDescending("activeUsers")], limit: 10)
    }

    private static func report(_ range: DateRangeOption, _ streamID: String?, dimension: String, metric: String,
                               orderBys: [RunReportRequest.OrderBy], limit: Int? = nil) -> RunReportRequest {
        let current = range.analyticsCurrent
        return RunReportRequest(
            dateRanges: [.init(startDate: current.start, endDate: current.end)],
            dimensions: [.init(name: dimension)],
            metrics: [.init(name: metric)],
            dimensionFilter: streamID.map(RunReportRequest.DimensionFilter.stream),
            orderBys: orderBys,
            limit: limit.map(String.init))
    }

    // MARK: - Parsing

    /// Rows with dimension value `date_range_0` are the current period, `date_range_1` the previous.
    static func parseKPIs(_ data: Data) throws -> [KPI] {
        kpis(from: try RunReportResponse.decode(data))
    }

    static func parseDaily(_ data: Data) throws -> [DailyPoint] {
        dailyPoints(from: try RunReportResponse.decode(data))
    }

    static func parseCounts(_ data: Data) throws -> [NamedCount] {
        namedCounts(from: try RunReportResponse.decode(data))
    }

    static func kpis(from response: RunReportResponse) -> [KPI] {
        var current = [Double](repeating: 0, count: kpiMetrics.count)
        var previous: [Double]?
        for row in response.rows ?? [] {
            let metrics = row.metrics
            guard metrics.count >= kpiMetrics.count else { continue }
            switch row.dimensions.first {
            case "date_range_1": previous = Array(metrics.prefix(kpiMetrics.count))
            case "date_range_0", nil: current = Array(metrics.prefix(kpiMetrics.count))
            default: continue
            }
        }
        func avgEngagement(_ m: [Double]) -> Double { m[0] > 0 ? m[3] / m[0] : 0 }
        func kpi(_ id: String, _ title: String, _ value: (([Double]) -> Double)) -> KPI {
            KPI(id: id, title: title, value: value(current), previous: previous.map(value))
        }
        return [
            kpi("activeUsers", "Active users") { $0[0] },
            kpi("newUsers", "New users") { $0[1] },
            kpi("sessions", "Sessions") { $0[2] },
            kpi("avgEngagement", "Avg. engagement time", avgEngagement),
            kpi("eventCount", "Events") { $0[4] },
        ]
    }

    static func dailyPoints(from response: RunReportResponse) -> [DailyPoint] {
        (response.rows ?? []).compactMap { row in
            guard let day = row.dimensions.first.flatMap(parseDay), let value = row.metrics.first else { return nil }
            return DailyPoint(date: day, value: Int(value))
        }
        .sorted { $0.date < $1.date }
    }

    static func namedCounts(from response: RunReportResponse) -> [NamedCount] {
        (response.rows ?? []).compactMap { row in
            guard let name = row.dimensions.first, let value = row.metrics.first else { return nil }
            return NamedCount(name: name, count: Int(value))
        }
    }

    /// `yyyyMMdd` as midnight UTC.
    static func parseDay(_ text: String) -> Date? {
        guard text.count == 8, text.allSatisfy(\.isASCII), let number = Int(text) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar.date(from: DateComponents(year: number / 10_000, month: number / 100 % 100, day: number % 100))
    }
}
