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
    private let billingStatus: Int
    private let dryRunBytes: Int64
    private let failingRuns: Int
    private let failure: Failure
    private let runDelay: Duration?
    private let dryRunDelay: Duration?
    private var runsSeen = 0

    enum Failure { case status(Int), urlError }

    init(tablesStatus: Int = 200, billing: String = "billing_enabled", billingStatus: Int = 200, dryRunBytes: Int64 = 1_048_576,
         failingRuns: Int = 0, failure: Failure = .status(400), runDelay: Duration? = nil, dryRunDelay: Duration? = nil) {
        self.tablesStatus = tablesStatus
        self.billing = billing
        self.billingStatus = billingStatus
        self.dryRunBytes = dryRunBytes
        self.failingRuns = failingRuns
        self.failure = failure
        self.runDelay = runDelay
        self.dryRunDelay = dryRunDelay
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
        let isQuery = url.hasSuffix("/queries") && request.httpMethod == "POST"
        let isDryRun = isQuery && ((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any])?["dryRun"] as? Bool == true
        let (status, data): (Int, Data) = try lock.withLock {
            recorded.append(request)
            if url.contains("cloudbilling.googleapis.com") { return (billingStatus, Fixture.data(billing)) }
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
                    switch failure {
                    case .urlError: throw URLError(.timedOut)
                    case let .status(code):
                        return (code, Data(#"{"error":{"code":\#(code),"message":"Job failed","status":"\#(code == 400 ? "INVALID_ARGUMENT" : "UNAVAILABLE")"}}"#.utf8))
                    }
                }
                return (200, Fixture.data("bq_query_complete"))
            }
            return (404, Data("{}".utf8))
        }
        // Delays honour cancellation like URLSession does.
        if isDryRun, let dryRunDelay { try await Task.sleep(for: dryRunDelay) }
        if isQuery, !isDryRun, let runDelay { try await Task.sleep(for: runDelay) }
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
                      key: PerformanceKey? = nil, policy: CostPolicy = .init(),
                      cache: PerformanceReportCache? = nil, billing: BillingCache? = nil,
                      refresh: Bool = true) async {
        let client = GoogleAPIClient(transport: transport, tokens: FakeTokenProvider())
        await loader.load(client: client, context: ctx, key: key ?? self.key, app: app, policy: policy,
                          cache: cache, billingCache: billing, refresh: refresh)
    }

    private final class BillingBox: @unchecked Sendable { @MainActor var values: [String: BillingStatus] = [:] }
    private func billingCache(_ box: BillingBox) -> BillingCache {
        BillingCache(read: { box.values[$0] }, write: { box.values[$0] = $1 })
    }

    /// Waits (bounded) until `condition` holds.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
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

        guard case let .needsConfirmation(decision, policy, _) = loader.phase,
              case let .needsConfirmation(usd, fraction) = decision else { Issue.record("got \(loader.phase)"); return }
        #expect(policy == CostPolicy())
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

        await loader.confirm(expected: try #require(loader.coordinator.key))
        guard case let .loaded(_, warning) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        guard case .needsConfirmation = warning else { Issue.record("expected the over-limit banner, got \(String(describing: warning))"); return }
        #expect(transport.realJobs.count == 4)
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == tib - mib + 40 * mib)
    }

    @Test func unknownBillingCountsUsageOfEveryAccount() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport(billing: "error_permission_denied", billingStatus: 403)
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .needsConfirmation(.needsConfirmation, _, _) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.realJobs.isEmpty)
    }

    @Test func billedAccountCountsUsageRecordedUnderUnknownBilling() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: "unknown:other", projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        guard case .needsConfirmation(.needsConfirmation, _, _) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(transport.realJobs.isEmpty)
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
        // A 400 means BigQuery refused the job: only the three jobs that ran are counted.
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

    // MARK: - Recording on cancel and failure

    @Test func cancellingMidRunRecordsTheStartedJobs() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport(runDelay: .seconds(10))
        let loader = PerformanceLoader()
        let task = Task { await load(loader, transport, ctx) }
        await waitUntil { transport.realJobs.count == 4 }
        #expect(transport.realJobs.count == 4)
        task.cancel()
        await task.value
        // Each job was accepted by BigQuery, so it's counted at its billable estimate (10 MiB).
        let rows = try entries(ctx)
        #expect(rows.count == 4)
        #expect(rows.allSatisfy { $0.ledgerKey == billedKey && $0.bytesBilled == 10 * mib })
    }

    @Test func cancellingDuringDryRunsRecordsNothing() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport(dryRunDelay: .seconds(10))
        let loader = PerformanceLoader()
        let task = Task { await load(loader, transport, ctx) }
        await waitUntil { transport.dryRuns.count == 4 }
        task.cancel()
        await task.value
        #expect(transport.realJobs.isEmpty)
        #expect(try entries(ctx).isEmpty)
    }

    @Test func serverErrorsAreRecordedAtTheEstimate() async throws {
        let ctx = try inMemoryContext()
        let loader = PerformanceLoader()
        await load(loader, PerformanceTransport(failingRuns: 1, failure: .status(503)), ctx)
        guard case .failed(.server(503, _)) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == 4 * 10 * mib)
    }

    @Test func networkErrorsAreRecordedAtTheEstimate() async throws {
        let ctx = try inMemoryContext()
        let loader = PerformanceLoader()
        await load(loader, PerformanceTransport(failingRuns: 2, failure: .urlError), ctx)
        guard case .failed(.network) = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(try entries(ctx).count == 4)
        #expect(try UsageLedger.monthToDate(ledgerKey: billedKey, at: .now, in: ctx) == 4 * 10 * mib)
    }

    @Test func dryRunsAreNeverRecorded() async throws {
        let ctx = try inMemoryContext()
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        await load(loader, transport, ctx) // stops at the confirmation after 4 dry runs
        #expect(transport.dryRuns.count == 4)
        #expect(try entries(ctx).count == 1)
    }

    @Test func rejectionClassification() {
        #expect(PerformanceLoader.wasRejected(GoogleAPIError.invalidArgument("x")))
        #expect(PerformanceLoader.wasRejected(GoogleAPIError.permissionDenied("x")))
        #expect(PerformanceLoader.wasRejected(GoogleAPIError.server(status: 409, message: "x")))
        #expect(!PerformanceLoader.wasRejected(GoogleAPIError.server(status: 500, message: "x")))
        #expect(!PerformanceLoader.wasRejected(GoogleAPIError.network("x")))
        #expect(!PerformanceLoader.wasRejected(CancellationError()))
        #expect(!PerformanceLoader.wasRejected(BigQueryService.QueryStillRunning(jobID: "j")))
    }

    // MARK: - Confirmation re-check

    @Test func confirmReevaluatesAndShowsAChangedDecision() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        let shownFor = try #require(loader.coordinator.key)
        guard case .needsConfirmation = loader.phase else { Issue.record("got \(loader.phase)"); return }

        // Another device records usage while the sheet is open: now all 40 MiB are over the free tier.
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: 1_073_741_824, at: .now, in: ctx)
        await loader.confirm(expected: shownFor)

        #expect(transport.realJobs.isEmpty)
        guard case let .needsConfirmation(.needsConfirmation(usd, _), _, _) = loader.phase else {
            Issue.record("got \(loader.phase)"); return
        }
        #expect(usd == CostGuard.costUSD(bytes: 40 * mib, pricePerTiB: CostPolicy().pricePerTiB))
        #expect(try entries(ctx).count == 2)
    }

    @Test func staleConfirmationForAnotherLoadDoesNothing() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx)
        let first = try #require(loader.coordinator.key)

        // The range changes; the new load also needs confirmation.
        await load(loader, transport, ctx, key: PerformanceKey(accountID: "acct", projectID: "p", appID: app.id, range: .last28))
        guard case .needsConfirmation = loader.phase else { Issue.record("got \(loader.phase)"); return }
        await loader.confirm(expected: first)

        #expect(transport.realJobs.isEmpty)
        guard case .needsConfirmation = loader.phase else { Issue.record("got \(loader.phase)"); return }
        #expect(loader.coordinator.key?.key.range == .last28)
        #expect(try entries(ctx).count == 1)
    }

    @Test func confirmationCarriesTheDecisionPolicy() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let loader = PerformanceLoader()
        let policy = CostPolicy(pricePerTiB: Decimal(string: "7.5")!)
        await load(loader, PerformanceTransport(), ctx, policy: policy)
        guard case let .needsConfirmation(.needsConfirmation(usd, _), shown, _) = loader.phase else {
            Issue.record("got \(loader.phase)"); return
        }
        #expect(shown == policy)
        #expect(usd == CostGuard.costUSD(bytes: 39 * mib, pricePerTiB: Decimal(string: "7.5")!))
    }

    // MARK: - Session cache

    @Test func revisitingShowsTheCachedReportWithoutQueries() async throws {
        let ctx = try inMemoryContext()
        let cache = PerformanceReportCache()
        let transport = PerformanceTransport()
        await load(PerformanceLoader(), transport, ctx, cache: cache, refresh: false)
        let afterFirst = transport.requests.count
        #expect(transport.realJobs.count == 4)

        // A new section view (new loader) for the same key: no BigQuery or billing request at all.
        let revisit = PerformanceLoader()
        await load(revisit, transport, ctx, cache: cache, refresh: false)
        guard case let .loaded(report, _) = revisit.phase else { Issue.record("got \(revisit.phase)"); return }
        #expect(report.appStart.count == 2)
        #expect(transport.requests.count == afterFirst)
        #expect(try entries(ctx).count == 4)

        // Pull-to-refresh bypasses the cache and goes through the size checks and guard again.
        await load(revisit, transport, ctx, cache: cache, refresh: true)
        #expect(transport.dryRuns.count == 8)
        #expect(transport.realJobs.count == 8)
        #expect(try entries(ctx).count == 8)
    }

    @Test func cacheIsPerKey() async throws {
        let ctx = try inMemoryContext()
        let cache = PerformanceReportCache()
        let transport = PerformanceTransport()
        await load(PerformanceLoader(), transport, ctx, cache: cache, refresh: false)
        await load(PerformanceLoader(), transport, ctx,
                   key: PerformanceKey(accountID: "acct", projectID: "p", appID: app.id, range: .last90),
                   cache: cache, refresh: false)
        #expect(transport.realJobs.count == 8)
    }

    @Test func confirmationIsNotCachedButTheConfirmedReportIs() async throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: billedKey, projectID: "other", bytes: tib - mib, at: .now, in: ctx)
        let cache = PerformanceReportCache()
        let transport = PerformanceTransport()
        let loader = PerformanceLoader()
        await load(loader, transport, ctx, cache: cache, refresh: false)
        #expect(cache.entry(for: key) == nil)
        await loader.confirm(expected: try #require(loader.coordinator.key))
        #expect(cache.entry(for: key)?.report.appStart.count == 2)
    }

    // MARK: - Billing cache

    @Test func billingStatusIsCachedAndReadBeforeFetching() async throws {
        let ctx = try inMemoryContext()
        let box = BillingBox()
        let transport = PerformanceTransport()
        await load(PerformanceLoader(), transport, ctx, billing: billingCache(box))
        #expect(box.values["p"] == .billed(accountID: "01AB23-CDEF45-678901"))
        let lookups = transport.requests.filter { $0.url?.host() == "cloudbilling.googleapis.com" }.count
        #expect(lookups == 1)

        await load(PerformanceLoader(), transport, ctx, billing: billingCache(box))
        #expect(transport.requests.filter { $0.url?.host() == "cloudbilling.googleapis.com" }.count == 1)
    }

    @Test func cachedBillingDecidesTheLedgerKey() async throws {
        let ctx = try inMemoryContext()
        let box = BillingBox()
        box.values["p"] = .noBilling
        await load(PerformanceLoader(), PerformanceTransport(), ctx, billing: billingCache(box))
        #expect(try entries(ctx).allSatisfy { $0.ledgerKey == "sandbox:p" })
    }

    @Test func unknownBillingIsNotReusedFromTheCache() async throws {
        let ctx = try inMemoryContext()
        let box = BillingBox()
        box.values["p"] = .unknown
        let transport = PerformanceTransport()
        await load(PerformanceLoader(), transport, ctx, billing: billingCache(box))
        #expect(box.values["p"] == .billed(accountID: "01AB23-CDEF45-678901"))
    }
}
