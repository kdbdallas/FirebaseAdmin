import Foundation
import SwiftData
import Testing
@testable import FirebaseAdmin

/// Answers BigQuery and Cloud Billing by URL and request body, so concurrent queries need no ordering.
private final class PerformanceTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let tablesStatus: Int
    private let billing: String
    private let dryRunBytes: Int64
    private let failingRuns: Int
    private var runsSeen = 0

    init(tablesStatus: Int = 200, billing: String = "billing_enabled", dryRunBytes: Int64 = 1_048_576, failingRuns: Int = 0) {
        self.tablesStatus = tablesStatus
        self.billing = billing
        self.dryRunBytes = dryRunBytes
        self.failingRuns = failingRuns
    }

    var requests: [URLRequest] { lock.withLock { recorded } }

    /// POSTed query bodies that were real jobs (not dry runs).
    var realJobs: [[String: Any]] { bodies.filter { $0["dryRun"] as? Bool != true } }
    var dryRuns: [[String: Any]] { bodies.filter { $0["dryRun"] as? Bool == true } }

    private var bodies: [[String: Any]] {
        requests.filter { $0.httpMethod == "POST" }.compactMap {
            $0.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        let (status, data): (Int, Data) = lock.withLock {
            recorded.append(request)
            if url.contains("cloudbilling.googleapis.com") { return (200, Fixture.data(billing)) }
            if url.hasSuffix("/datasets/firebase_performance/tables") {
                return tablesStatus == 200 ? (200, Fixture.data("bq_tables")) : (tablesStatus, Fixture.data("bq_dataset_not_found"))
            }
            if url.contains("/datasets/firebase_performance/tables/") { return (200, Fixture.data("bq_table_meta")) }
            if url.hasSuffix("/queries"), request.httpMethod == "POST" {
                let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any] ?? [:]
                if body["dryRun"] as? Bool == true {
                    return (200, Data(#"{"jobReference":{"projectId":"p","location":"US"},"totalBytesProcessed":"\#(dryRunBytes)","jobComplete":true}"#.utf8))
                }
                runsSeen += 1
                if runsSeen <= failingRuns {
                    return (400, Data(#"{"error":{"code":400,"message":"Syntax error","status":"INVALID_ARGUMENT"}}"#.utf8))
                }
                return (200, Fixture.data("bq_query_complete"))
            }
            return (404, Data("{}".utf8))
        }
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@MainActor @Suite struct PerformanceLoaderTests {
    let mib: Int64 = 1_048_576, tib: Int64 = 1_099_511_627_776
    let billedKey = "billingAccounts/01AB23-CDEF45-678901"
    let app = ProjectApp(id: "1:1:ios:a", displayName: "Example", identifier: "com.example.app", platform: .ios)
    var key: PerformanceKey { PerformanceKey(accountID: "acct", projectID: "p", appID: app.id, range: .last7) }

    private func entries(_ ctx: ModelContext) throws -> [UsageEntry] { try ctx.fetch(FetchDescriptor<UsageEntry>()) }

    private func load(_ loader: PerformanceLoader, _ transport: PerformanceTransport, _ ctx: ModelContext,
                      policy: CostPolicy = .init()) async {
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        await loader.load(client: client, context: ctx, key: key, app: app, policy: policy)
    }

    @Test func recordsUsageAfterRun() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport() // dry runs: 4 × 1 MiB, billed account
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)

        guard case let .loaded(report, warning) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(warning == nil)
        #expect(report.appStart.count == 2)
        #expect(report.bytesProcessed == 4 * mib)
        #expect(report.bytesBilled == 4 * 10 * mib)
        #expect(transport.dryRuns.count == 4)
        #expect(transport.realJobs.count == 4)
        #expect(transport.realJobs.allSatisfy { $0["maximumBytesBilled"] as? String == "10000000000" })
        // The 10 MiB minimum applies to every query.
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == 4 * 10 * mib)
        let rows = try entries(ctx)
        #expect(rows.count == 4)
        #expect(rows.allSatisfy { $0.projectID == "p" && $0.bytesBilled == 10 * mib })
    }

    @Test func cancellingTheConfirmationRecordsNothing() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)

        guard case let .needsConfirmation(decision, _) = loader.phase,
              case let .needsConfirmation(usd, fraction) = decision else { Issue.record("got \(loader.phase)"); return }
        // 40 MiB billable on top of 1 TiB − 1 MiB → 39 MiB over the free tier.
        #expect(usd == CostGuard.costUSD(bytes: 39 * mib, pricePerTiB: CostPolicy().pricePerTiB))
        #expect(fraction > 1)

        loader.declineConfirmation()
        guard case .blocked(.needsConfirmation) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.realJobs.isEmpty)
        #expect(try entries(ctx).count == 1)
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == tib - mib)
    }

    @Test func confirmingRunsTheQueriesAndRecordsThem() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .needsConfirmation = loader.phase else { Issue.record("got \(loader.phase)"); return }

        await loader.confirm()
        guard case let .loaded(_, warning) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        guard case .needsConfirmation = warning else { Issue.record("expected the over-limit banner, got \(String(describing: warning))"); return }
        #expect(transport.realJobs.count == 4)
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == tib - mib + 40 * mib)
    }

    @Test func warningIsShownWithTheReport() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "p", bytes: Int64(Double(tib) * 0.85), at: .now, in: ctx)
        let loader = PerformanceLoader()
        await load(loader, PerformanceTransport(), ctx)
        guard case let .loaded(_, warning) = loader.phase, case .proceedWithWarning = warning else {
            Issue.record("got \(loader.phase)"); return
        }
    }

    @Test func missingExportStopsBeforeAnyQuery() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport(tablesStatus: 404)
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .exportMissing = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.dryRuns.isEmpty && transport.realJobs.isEmpty)
    }

    @Test func noTableForThisApp() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        let other = ProjectApp(id: "1:1:ios:b", displayName: "Other", identifier: "com.example.other", platform: .ios)
        await loader.load(client: GoogleAPIClient(transport: transport, tokens: FakeTokenProvider()), context: ctx,
                          key: PerformanceKey(accountID: "acct", projectID: "p", appID: other.id, range: .last7),
                          app: other, policy: .init())
        guard case .noTableForApp = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.dryRuns.isEmpty)
    }

    @Test func sandboxOverTheLimitIsBlockedWithoutRunning() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: "sandbox:p", projectID: "p", bytes: tib, at: .now, in: ctx)
        let transport = PerformanceTransport(billing: "billing_disabled")
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .blocked(.sandboxLimitReached) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.realJobs.isEmpty)
        #expect(try entries(ctx).count == 1)
    }

    @Test func perQueryLimitBlocksWithoutRunning() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport(dryRunBytes: 20_000_000_000)
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .blocked(.blockedOverPerQueryLimit(20_000_000_000, 10_000_000_000)) = loader.phase else {
            Issue.record("got \(loader.phase)"); return
        }
        #expect(transport.realJobs.isEmpty)
        #expect(try entries(ctx).isEmpty)
    }

    @Test func failedJobsAreNotRecorded() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport(failingRuns: 1)
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .failed(.invalidArgument) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        // The three jobs that did run are still counted.
        #expect(try entries(ctx).count == 3)
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == 3 * 10 * mib)
    }

    @Test func sandboxUsageGoesToTheSandboxKey() async throws {
        let ctx = try inMemoryContext()
        let loader = PerformanceLoader()
        await load(loader, PerformanceTransport(billing: "billing_disabled"), ctx)
        guard case .loaded = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(try UsageLedger.monthToDate(ledgerKey: "sandbox:p", at: .now, in: ctx) == 4 * 10 * mib)
    }
}
