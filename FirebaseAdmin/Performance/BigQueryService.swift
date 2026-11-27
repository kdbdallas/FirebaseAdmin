import Foundation

/// Rows from a finished BigQuery job, every cell as BigQuery's string form (nil for NULL).
struct QueryResult: Sendable, Equatable {
    let rows: [[String?]]
    /// `totalBytesBilled` from the job when present, else the estimate the caller passed in.
    let bytesBilled: Int64
}

/// The Firebase Performance Monitoring export in BigQuery (`firebase_performance` dataset).
/// Every request carries the administered project as `targetProjectID`; jobs run in that project.
struct BigQueryService: Sendable {
    let client: GoogleAPIClient

    static let dataset = "firebase_performance"
    static let timeoutMs = 20_000
    static let maxPolls = 5

    /// The job was still running after the last poll. It may still finish (and bill) later.
    struct QueryStillRunning: Error, Equatable {
        let jobID: String
    }

    private static let base = "https://bigquery.googleapis.com/bigquery/v2/projects"

    // MARK: - Tables

    /// Table IDs in `firebase_performance`, or nil when the dataset doesn't exist (export off).
    func performanceTables(projectID: String) async throws -> [String]? {
        struct Page: Decodable {
            struct Table: Decodable { struct Ref: Decodable { var tableId: String }; var tableReference: Ref }
            var tables: [Table]?
            var nextPageToken: String?
        }
        var names: [String] = []
        var pageToken: String?
        repeat {
            var components = URLComponents(string: "\(Self.base)/\(projectID)/datasets/\(Self.dataset)/tables")!
            if let pageToken { components.queryItems = [URLQueryItem(name: "pageToken", value: pageToken)] }
            let page: Page
            do {
                page = try await client.decode(request(projectID, url: components.url!), as: Page.self)
            } catch GoogleAPIError.notFound {
                // Live: "Not found: Dataset <project>:firebase_performance" when export is off.
                return nil
            }
            names += (page.tables ?? []).map(\.tableReference.tableId)
            pageToken = page.nextPageToken.flatMap { $0.isEmpty ? nil : $0 }
        } while pageToken != nil
        return names
    }

    /// The column to filter partitions on: the partitioning field, or ingestion time.
    func partitionColumn(projectID: String, table: String) async throws -> String {
        struct Table: Decodable {
            struct Partitioning: Decodable { var field: String? }
            var timePartitioning: Partitioning?
        }
        var components = URLComponents(string: "\(Self.base)/\(projectID)/datasets/\(Self.dataset)/tables")!
        components.path += "/\(table)"
        let meta = try await client.decode(request(projectID, url: components.url!), as: Table.self)
        return meta.timePartitioning?.field.flatMap { $0.isEmpty ? nil : $0 } ?? "_PARTITIONTIME"
    }

    // MARK: - Queries

    /// Bytes the query would process (`dryRun: true`). Dry runs are free and never billed.
    func dryRun(projectID: String, sql: String) async throws -> Int64 {
        let response = try await query(projectID: projectID, body: [
            "query": sql, "useLegacySql": false, "dryRun": true, "timeoutMs": Self.timeoutMs,
        ])
        guard let bytes = response.totalBytesProcessed.flatMap(Int64.init) else {
            throw GoogleAPIError.decoding("Dry run returned no totalBytesProcessed")
        }
        return bytes
    }

    /// Runs the query with `maximumBytesBilled`, polling up to five times while the job runs.
    /// `estimatedBytesBilled` is reported when Google doesn't return `totalBytesBilled`
    /// (`getQueryResults` never does).
    func run(projectID: String, sql: String, maxBytesBilled: Int64, estimatedBytesBilled: Int64) async throws -> QueryResult {
        var response = try await query(projectID: projectID, body: [
            "query": sql, "useLegacySql": false, "maximumBytesBilled": String(maxBytesBilled),
            "timeoutMs": Self.timeoutMs,
        ])
        var polls = 0
        while response.jobComplete != true {
            guard let jobID = response.jobReference?.jobId else {
                throw GoogleAPIError.decoding("Incomplete query returned no job ID")
            }
            guard polls < Self.maxPolls else { throw QueryStillRunning(jobID: jobID) }
            polls += 1
            var components = URLComponents(string: "\(Self.base)/\(projectID)/queries")!
            components.path += "/\(jobID)"
            components.queryItems = (response.jobReference?.location).map { [URLQueryItem(name: "location", value: $0)] } ?? []
            components.queryItems?.append(URLQueryItem(name: "timeoutMs", value: String(Self.timeoutMs)))
            response = try await client.decode(request(projectID, url: components.url!), as: Response.self)
        }
        let rows = (response.rows ?? []).map { $0.f.map(\.v) }
        return QueryResult(rows: rows, bytesBilled: response.totalBytesBilled.flatMap(Int64.init) ?? estimatedBytesBilled)
    }

    // MARK: - Private

    /// Shared shape of `jobs.query` and `jobs.getQueryResults` responses (int64 values are strings).
    private struct Response: Decodable {
        struct JobReference: Decodable { var jobId: String?; var location: String? }
        struct Row: Decodable {
            struct Cell: Decodable {
                var v: String?
                private enum CodingKeys: String, CodingKey { case v }
                init(from decoder: any Decoder) throws {
                    // Our queries select scalars only; a nested value would decode as nil.
                    let container = try decoder.container(keyedBy: CodingKeys.self)
                    v = try? container.decodeIfPresent(String.self, forKey: .v)
                }
            }
            var f: [Cell]
        }
        var jobReference: JobReference?
        var jobComplete: Bool?
        var totalBytesProcessed: String?
        var totalBytesBilled: String?
        var rows: [Row]?
    }

    private func query(projectID: String, body: [String: Any]) async throws -> Response {
        let data = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        var request = request(projectID, url: URL(string: "\(Self.base)/\(projectID)/queries")!)
        request.method = "POST"
        request.body = data
        return try await client.decode(request, as: Response.self)
    }

    private func request(_ projectID: String, url: URL) -> APIRequest {
        APIRequest(api: .bigQuery, url: url, targetProjectID: projectID)
    }
}
