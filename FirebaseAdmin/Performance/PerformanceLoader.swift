import Foundation
import Observation
import OSLog
import SwiftData

struct PerformanceKey: Hashable, Sendable {
    let accountID: String
    let projectID: String
    let appID: String
    let range: DateRangeOption
}

/// Reports loaded this session, so revisiting the section doesn't run (and bill) the queries
/// again. In memory only; pull-to-refresh and Retry bypass it.
@MainActor
final class PerformanceReportCache {
    struct Entry: Sendable {
        let report: PerformanceReport
        let warning: CostDecision?
    }

    private var entries: [PerformanceKey: Entry] = [:]

    init() {}

    func entry(for key: PerformanceKey) -> Entry? { entries[key] }

    func store(_ entry: Entry, for key: PerformanceKey) { entries[key] = entry }
}

/// Reads and writes the session's billing status per project (`AppServices.billingByProject`).
struct BillingCache {
    let read: @MainActor (String) -> BillingStatus?
    let write: @MainActor (String, BillingStatus) -> Void
}

/// State of the Performance section for one account, project, app and range.
///
/// Flow: list tables → find this app's table → partition column → dry-run all four queries →
/// billing status → month-to-date usage → `CostGuard` → (confirmation when needed, re-checked
/// just before running) → run the four queries with `maximumBytesBilled` → record each job's
/// billed bytes in `UsageLedger`. Dry runs are never recorded. A job that BigQuery may have
/// started is recorded even when it fails or the load is cancelled (at its billable estimate when
/// Google didn't report the bytes); only a 4xx rejection from BigQuery is left out.
@MainActor @Observable
final class PerformanceLoader {
    enum Phase {
        case checking
        case exportMissing
        case noTableForApp
        /// `policy` is the one the decision was made with (its price is shown); `run` starts the
        /// queries the user just agreed to pay for.
        case needsConfirmation(CostDecision, policy: CostPolicy, run: @MainActor () -> Void)
        /// Not run: over the per-query limit, over the sandbox limit, or a declined confirmation.
        case blocked(CostDecision)
        case loaded(PerformanceReport, warning: CostDecision?)
        case failed(GoogleAPIError)
    }

    enum QueryKind: Sendable, CaseIterable { case appStart, network, screens, customTraces }

    /// One checked query, ready to run.
    struct PlannedQuery: Sendable {
        let kind: QueryKind
        let sql: String
        /// Dry-run `totalBytesProcessed`.
        let estimate: Int64
    }

    /// Everything a confirmed run needs, so it doesn't repeat the size checks.
    struct Plan: Sendable {
        let key: PerformanceKey
        let billing: BillingStatus
        let ledgerKey: String
        let queries: [PlannedQuery]
        /// The policy the decision was made with.
        let policy: CostPolicy

        var projectID: String { key.projectID }
        var estimates: [Int64] { queries.map(\.estimate) }
    }

    enum Outcome: Sendable {
        case exportMissing
        case noTableForApp
        case needsConfirmation(Plan, CostDecision)
        case blocked(CostDecision)
        case loaded(PerformanceReport, warning: CostDecision?)
    }

    /// `generation` changes whenever a load must not keep showing the previous outcome (a
    /// confirmed run, or a reload of anything but a report), so the section shows progress.
    struct LoadKey: Hashable, Sendable {
        let key: PerformanceKey
        let generation: Int
    }

    let coordinator = LoadCoordinator<LoadKey, Outcome>()
    private var declinedKey: LoadKey?

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var client: GoogleAPIClient?
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var cache: PerformanceReportCache?
    @ObservationIgnored private var billingCache: BillingCache?
    @ObservationIgnored private let now: @Sendable () -> Date

    private static let logger = Logger(subsystem: "FirebaseAdmin", category: "Performance")

    init(now: @escaping @Sendable () -> Date = { Date.now }) {
        self.now = now
    }

    var refreshError: GoogleAPIError? { coordinator.refreshError }

    var phase: Phase {
        switch coordinator.state {
        case .idle, .loading: return .checking
        case let .failed(error): return .failed(error)
        case let .loaded(outcome):
            switch outcome {
            case .exportMissing: return .exportMissing
            case .noTableForApp: return .noTableForApp
            case let .needsConfirmation(plan, decision):
                guard let key = coordinator.key else { return .checking }
                if declinedKey == key { return .blocked(decision) }
                // Bound to the load it was shown for: a stale sheet can't run another load's plan.
                return .needsConfirmation(decision, policy: plan.policy, run: { [weak self] in
                    guard let self else { return }
                    Task { await self.confirm(expected: key) }
                })
            case let .blocked(decision): return .blocked(decision)
            case let .loaded(report, warning): return .loaded(report, warning: warning)
            }
        }
    }

    /// Loads `key`. A report already loaded this session is shown from `cache` without running
    /// any query unless `refresh` is set (pull-to-refresh, Retry), which always goes through the
    /// size checks and cost guard again.
    func load(client: GoogleAPIClient, context: ModelContext, key: PerformanceKey, app: ProjectApp,
              policy: CostPolicy, cache: PerformanceReportCache? = nil, billingCache: BillingCache? = nil,
              refresh: Bool = true) async {
        self.client = client
        self.billingCache = billingCache
        self.context = context
        self.cache = cache
        declinedKey = nil
        // Only a shown report stays on screen while it refreshes; anything else shows progress.
        let showsReport = if case .loaded(.loaded) = coordinator.state { true } else { false }
        if !showsReport || coordinator.key?.key != key { generation += 1 }
        let loadKey = LoadKey(key: key, generation: generation)
        if !refresh, let cached = cache?.entry(for: key) {
            await coordinator.load(key: loadKey) { .loaded(cached.report, warning: cached.warning) }
            return
        }
        await coordinator.load(key: loadKey) { [self] in
            try await check(client: client, key: key, app: app, policy: policy)
        }
    }

    /// Runs the queries the user confirmed in the cost sheet, if the sheet still belongs to the
    /// current load (`expected`). The cost guard is evaluated again first; when its decision has
    /// changed (e.g. usage recorded meanwhile), that new decision is acted on instead.
    func confirm(expected: LoadKey) async {
        guard coordinator.key == expected,
              case let .loaded(.needsConfirmation(plan, decision)) = coordinator.state,
              let client else { return }
        declinedKey = nil
        generation += 1
        await coordinator.load(key: LoadKey(key: expected.key, generation: generation)) { [self] in
            try await runConfirmed(plan, decision: decision, client: client)
        }
    }

    private func runConfirmed(_ plan: Plan, decision: CostDecision, client: GoogleAPIClient) async throws -> Outcome {
        let current = try reevaluate(plan)
        guard current == decision else { return try await act(on: current, plan: plan, client: client) }
        return try await finish(plan, warning: decision, client: client)
    }

    /// The user cancelled the cost sheet: nothing runs and the section explains why.
    func declineConfirmation() {
        guard case .loaded(.needsConfirmation) = coordinator.state else { return }
        declinedKey = coordinator.key
    }

    /// Shows the cost sheet again after it was declined.
    func reviewConfirmation() {
        declinedKey = nil
    }

    // MARK: - Steps

    private func check(client: GoogleAPIClient, key: PerformanceKey, app: ProjectApp, policy: CostPolicy) async throws -> Outcome {
        let bigQuery = BigQueryService(client: client)
        let projectID = key.projectID
        guard let tables = try await bigQuery.performanceTables(projectID: projectID) else { return .exportMissing }
        guard let table = PerformanceQueries.matchingTable(for: app, in: tables) else { return .noTableForApp }
        let column = try await bigQuery.partitionColumn(projectID: projectID, table: table)

        let days = key.range.days
        let queries: [(QueryKind, String)] = [
            (.appStart, PerformanceQueries.appStart(table: table, partitionColumn: column, days: days)),
            (.network, PerformanceQueries.network(table: table, partitionColumn: column, days: days)),
            (.screens, PerformanceQueries.screens(table: table, partitionColumn: column, days: days)),
            (.customTraces, PerformanceQueries.customTraces(table: table, partitionColumn: column, days: days)),
        ]
        let estimates = try await withThrowingTaskGroup(of: (Int, Int64).self) { group in
            for (index, query) in queries.enumerated() {
                group.addTask { (index, try await bigQuery.dryRun(projectID: projectID, sql: query.1)) }
            }
            var estimates = [Int64](repeating: 0, count: queries.count)
            for try await (index, bytes) in group { estimates[index] = bytes }
            return estimates
        }

        let billing: BillingStatus
        if let cached = billingCache?.read(projectID), cached != .unknown {
            billing = cached
        } else {
            billing = await BillingService(client: client).status(projectID: projectID)
            // `status` reports a cancelled lookup as `.unknown`; never act on, cache or record under that.
            try Task.checkCancellation()
            billingCache?.write(projectID, billing)
        }
        let plan = Plan(key: key, billing: billing, ledgerKey: billing.ledgerKey(projectID: projectID),
                        queries: zip(queries, estimates).map { PlannedQuery(kind: $0.0, sql: $0.1, estimate: $1) },
                        policy: policy)
        return try await act(on: try reevaluate(plan), plan: plan, client: client)
    }

    /// The cost guard's decision for `plan` against the ledger as it is now.
    private func reevaluate(_ plan: Plan) throws -> CostDecision {
        let monthToDate = try UsageLedger.monthToDate(for: plan.billing, projectID: plan.projectID,
                                                      at: now(), in: try ledgerContext())
        return CostGuard.evaluate(queryEstimates: plan.estimates, monthToDate: monthToDate,
                                  billing: plan.billing, policy: plan.policy)
    }

    private func act(on decision: CostDecision, plan: Plan, client: GoogleAPIClient) async throws -> Outcome {
        switch decision {
        case .proceed:
            return try await finish(plan, warning: nil, client: client)
        case .proceedWithWarning:
            return try await finish(plan, warning: decision, client: client)
        case .needsConfirmation:
            return .needsConfirmation(plan, decision)
        case .blockedOverPerQueryLimit, .sandboxLimitReached:
            return .blocked(decision)
        }
    }

    /// Runs the plan and remembers the report for this session.
    private func finish(_ plan: Plan, warning: CostDecision?, client: GoogleAPIClient) async throws -> Outcome {
        let report = try await execute(plan, client: client)
        cache?.store(.init(report: report, warning: warning), for: plan.key)
        return .loaded(report, warning: warning)
    }

    /// Runs every planned query and records each one as it ends. One failure doesn't stop the
    /// others (they are already billing), and is reported once all have ended.
    private func execute(_ plan: Plan, client: GoogleAPIClient) async throws -> PerformanceReport {
        let bigQuery = BigQueryService(client: client)
        var results: [QueryKind: QueryResult] = [:]
        var firstError: (any Error)?
        var billed: Int64 = 0

        // The group body runs on the main actor; `record` is synchronous, so a cancelled load still
        // records every job as its child task ends.
        await withTaskGroup(of: (PlannedQuery, Result<QueryResult, any Error>).self) { group in
            for query in plan.queries {
                group.addTask {
                    do {
                        return (query, .success(try await bigQuery.run(
                            projectID: plan.projectID, sql: query.sql, maxBytesBilled: plan.policy.maxBytesBilledPerQuery,
                            estimatedBytesBilled: CostGuard.billableBytes(query.estimate))))
                    } catch {
                        return (query, .failure(error))
                    }
                }
            }
            for await (query, result) in group {
                switch result {
                case let .success(result):
                    results[query.kind] = result
                    billed += result.bytesBilled
                    record(plan, bytes: result.bytesBilled)
                case let .failure(error):
                    if !Self.wasRejected(error) {
                        // The job may be running or done in BigQuery even though we have no answer.
                        let estimate = CostGuard.billableBytes(query.estimate)
                        billed += estimate
                        record(plan, bytes: estimate)
                    }
                    firstError = firstError ?? (error is BigQueryService.QueryStillRunning
                        ? GoogleAPIError.server(status: 504, message: "BigQuery is still running a Performance query. Pull to refresh in a moment.")
                        : error)
                }
            }
        }
        try Task.checkCancellation()
        if let firstError { throw firstError }

        return PerformanceReport(
            appStart: AppStartDay.parse(results[.appStart]?.rows ?? []),
            network: NetworkPattern.parse(results[.network]?.rows ?? []),
            screens: ScreenRendering.parse(results[.screens]?.rows ?? []),
            customTraces: TraceDuration.parse(results[.customTraces]?.rows ?? []),
            bytesProcessed: plan.queries.reduce(0) { $0 + $1.estimate },
            bytesBilled: billed)
    }

    /// True for an HTTP 4xx answer from BigQuery: the job was refused (or failed) without billing.
    /// Anything else (cancellation, network errors, 5xx, timeouts) may hide a billed job.
    static func wasRejected(_ error: any Error) -> Bool {
        switch error as? GoogleAPIError {
        case .serviceDisabled, .permissionDenied, .analyticsPropertyAccess, .missingScope, .unauthenticated,
             .notFound, .conflict, .invalidArgument: true
        case .quotaExceeded: true // 429 / RESOURCE_EXHAUSTED: refused before running
        case let .server(status, _): (400..<500).contains(status)
        case .network, .decoding, nil: false
        }
    }

    /// Adds one ledger entry. Synchronous on the main actor, so it also runs during cancellation;
    /// the ledger key was fixed before any job started.
    private func record(_ plan: Plan, bytes: Int64) {
        do {
            try UsageLedger.record(ledgerKey: plan.ledgerKey, projectID: plan.projectID, bytes: bytes,
                                   at: now(), in: try ledgerContext())
        } catch {
            Self.logger.error("Recording BigQuery usage failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func ledgerContext() throws -> ModelContext {
        guard let context else { throw GoogleAPIError.server(status: 0, message: "The usage ledger isn't available.") }
        return context
    }
}
