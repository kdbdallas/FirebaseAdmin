import Foundation

/// Breaks one overview row down by another dimension.
extension AnalyticsService {
    private static let notSet = "(not set)"

    static func breakdownRequest(_ subject: DrillSubject, by dimension: BreakdownDimension,
                                 range: DateRangeOption, streamID: String?) -> RunReportRequest {
        let current = range.analyticsCurrent
        let metric = dimension.metric(for: subject.kind).name
        let filters = [RunReportRequest.DimensionFilter.exact(subject.kind.filterField, subject.name)]
            + (streamID.map { [.stream($0)] } ?? [])
        return RunReportRequest(
            dateRanges: [.init(startDate: current.start, endDate: current.end)],
            dimensions: dimension.apiNames.map { .init(name: $0) },
            metrics: [.init(name: metric)],
            dimensionFilter: .all(filters),
            orderBys: [.metricDescending(metric)],
            limit: "25")
    }

    static func breakdownRows(from response: RunReportResponse, dimension: BreakdownDimension) -> [BreakdownRow] {
        (response.rows ?? []).compactMap { row in
            let values = row.dimensions
            guard let first = values.first, let count = row.metrics.first else { return nil }
            let title: String
            var subtitle: String?
            if dimension == .screens {
                // SwiftUI apps often report no useful screen name, only a class.
                let screenClass = values.count > 1 && isSet(values[1]) ? values[1] : nil
                title = isSet(first) ? first : screenClass ?? notSet
                subtitle = isSet(first) ? screenClass : nil
            } else {
                if case .custom = dimension, !isSet(first) { return nil }
                title = first.isEmpty ? notSet : first
            }
            return BreakdownRow(id: values.joined(separator: "\u{1F}"), title: title, subtitle: subtitle, count: Int(count))
        }
    }

    func breakdown(_ subject: DrillSubject, by dimension: BreakdownDimension, propertyID: String,
                   range: DateRangeOption, streamID: String?, projectID: String?) async throws -> BreakdownResult {
        let request = Self.breakdownRequest(subject, by: dimension, range: range, streamID: streamID)
        let response = try RunReportResponse.decode(try await run(request, propertyID, projectID))
        return BreakdownResult(rows: Self.breakdownRows(from: response, dimension: dimension),
                               quota: response.propertyQuota)
    }

    static func parseCustomDimensions(_ data: Data) throws -> [CustomDimension] {
        struct Metadata: Decodable {
            struct Dimension: Decodable { var apiName: String?; var uiName: String? }
            var dimensions: [Dimension]?
        }
        let prefix = "customEvent:"
        do {
            return try JSONDecoder.google.decode(Metadata.self, from: data).dimensions?.compactMap { dimension in
                guard let apiName = dimension.apiName, apiName.hasPrefix(prefix) else { return nil }
                let parameter = apiName.dropFirst(prefix.count).prefix { $0 != "[" }
                return CustomDimension(apiName: apiName, label: dimension.uiName ?? String(parameter))
            } ?? []
        } catch {
            throw GoogleAPIError.decoding(String(describing: error))
        }
    }

    func customDimensions(propertyID: String, projectID: String?) async throws -> [CustomDimension] {
        guard let url = URL(string: "https://analyticsdata.googleapis.com/v1beta/properties/\(propertyID)/metadata") else {
            throw GoogleAPIError.decoding("Invalid property ID \(propertyID)")
        }
        let data = try await client.data(APIRequest(api: .analyticsData, url: url, targetProjectID: projectID))
        return try Self.parseCustomDimensions(data)
    }

    private static func isSet(_ value: String) -> Bool { !value.isEmpty && value != notSet }
}
