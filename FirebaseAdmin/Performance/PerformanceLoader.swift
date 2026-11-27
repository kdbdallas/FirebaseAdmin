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

/// State of the Performance section for one account, project, app and range.
///
/// Flow: list tables → find this app's table → partition column → dry-run all four queries →
/// billing status → month-to-date usage → `CostGuard` → (confirmation when needed) → run the four
/// queries with `maximumBytesBilled` → record each finished job's billed bytes in `UsageLedger`.
/// Dry runs, failed jobs and cancelled loads are never recorded.
@MainActor @Observable
final class PerformanceLoader {
    enum Phase {
        case checking
        case exportMissing
        case noTableForApp
        /// `run` starts the queries the user just agreed to pay for.
        case needsConfirmation(CostDecision, run: @MainActor () -> Void)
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
        let projectID: String
        let ledgerKey: String
        let queries: [PlannedQuery]
        let maxBytesBilled: Int64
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
            case let .needsConfirmation(_, decision):
                if let declinedKey, declinedKey == coordinator.key { return .blocked(decision) }
                return .needsConfirmation(decision, run: { [weak self] in
                    guard let self else { return }
                    Task { await self.confirm() }
                })
            case let .blocked(decision): return .blocked(decision)
            case let .loaded(report, warning): return .loaded(report, warning: warning)
            }
        }
    }

    func load(client: GoogleAPIClient, context: ModelContext, key: PerformanceKey, app: ProjectApp, policy: CostPolicy) async {
        self.client = client
        self.context = context
        declinedKey = nil
        // Only a shown report stays on screen while it refreshes; anything else shows progress.
        let showsReport = if case .loaded(.loaded) = coordinator.state { true } else { false }
        if !showsReport || coordinator.key?.key != key { generation += 1 }
        let loadKey = LoadKey(key: key, generation: generation)
        await coordinator.load(key: loadKey) { [self] in
            try await check(client: client, key: key, app: app, policy: policy)
        }
    }

    /// Runs the queries the user confirmed in the cost sheet.
    func confirm() async {
        guard case let .loaded(.needsConfirmation(plan, decision)) = coordinator.state,
              let current = coordinator.key, let client else { return }
        declinedKey = nil
        generation += 1
        await coordinator.load(key: LoadKey(key: current.key, generation: generation)) { [self] in
            .loaded(try await execute(plan, client: client), warning: decision)
        }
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

        let billing = await BillingService(client: client).status(projectID: projectID)
        // `status` reports a cancelled lookup as `.unknown`; never act on (or record under) that.
        try Task.checkCancellation()
        let ledgerKey = billing.ledgerKey(projectID: projectID)
        let monthToDate = try UsageLedger.monthToDate(ledgerKey: ledgerKey, at: now(), in: try ledgerContext())

        let decision = CostGuard.evaluate(queryEstimates: estimates, monthToDate: monthToDate,
                                          billing: billing, policy: policy)
        let plan = Plan(projectID: projectID, ledgerKey: ledgerKey,
                        queries: zip(queries, estimates).map { PlannedQuery(kind: $0.0, sql: $0.1, estimate: $1) },
                        maxBytesBilled: policy.maxBytesBilledPerQuery)
        switch decision {
        case .proceed:
            return .loaded(try await execute(plan, client: client), warning: nil)
        case .proceedWithWarning:
            return .loaded(try await execute(plan, client: client), warning: decision)
        case .needsConfirmation:
            return .needsConfirmation(plan, decision)
        case .blockedOverPerQueryLimit, .sandboxLimitReached:
            return .blocked(decision)
        }
    }

    /// Runs every planned query, recording each one that finishes. One failure doesn't stop the
    /// others (they are already billing), and is reported once all have ended.
    private func execute(_ plan: Plan, client: GoogleAPIClient) async throws -> PerformanceReport {
        let bigQuery = BigQueryService(client: client)
        var results: [QueryKind: QueryResult] = [:]
        var firstError: (any Error)?
        var billed: Int64 = 0

        await withTaskGroup(of: (PlannedQuery, Result<QueryResult, any Error>).self) { group in
            for query in plan.queries {
                group.addTask {
                    do {
                        return (query, .success(try await bigQuery.run(
                            projectID: plan.projectID, sql: query.sql, maxBytesBilled: plan.maxBytesBilled,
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
                case .failure(is BigQueryService.QueryStillRunning):
                    // The job keeps running and will most likely bill: count its estimate.
                    record(plan, bytes: CostGuard.billableBytes(query.estimate))
                    firstError = firstError ?? GoogleAPIError.server(
                        status: 504, message: "BigQuery is still running a Performance query. Pull to refresh in a moment.")
                case let .failure(error):
                    firstError = firstError ?? error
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

    /// Adds one ledger entry for a finished job (skipped once the load is cancelled).
    private func record(_ plan: Plan, bytes: Int64) {
        guard !Task.isCancelled else { return }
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
