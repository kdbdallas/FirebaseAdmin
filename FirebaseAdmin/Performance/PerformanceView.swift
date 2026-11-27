import Charts
import SwiftUI

/// The Performance section: Firebase Performance Monitoring data from the BigQuery export, with a
/// size check and cost guard before any query runs.
struct PerformanceView: View {
    let project: FirebaseProject
    let app: ProjectApp?
    let range: DateRangeOption
    let accountID: String

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var context
    @State private var loader = PerformanceLoader()

    private var key: PerformanceKey? {
        app.map { PerformanceKey(accountID: accountID, projectID: project.id, appID: $0.id, range: range) }
    }

    /// BigQuery uses the default quota mode (no `x-goog-user-project`); jobs run in the project.
    private var client: GoogleAPIClient {
        services.client(for: accountID, overrides: [.bigQuery: .oauthClientProject])
    }

    var body: some View {
        if let app, let key {
            PerformancePhaseView(
                phase: loader.phase, project: project, app: app,
                refreshError: loader.refreshError,
                reload: { await load(app: app, key: key, refresh: true) },
                decline: { loader.declineConfirmation() },
                review: { loader.reviewConfirmation() })
            // Entering the section shows this session's report for the key without re-running
            // (and re-billing) the queries; pull-to-refresh and Retry run them again.
            .task(id: key) { await load(app: app, key: key, refresh: false) }
        } else {
            ContentUnavailableView("No apps", systemImage: "speedometer",
                                   description: Text("Add an app to this project to see performance data."))
        }
    }

    private func load(app: ProjectApp, key: PerformanceKey, refresh: Bool) async {
        await loader.load(client: client, context: context, key: key, app: app, policy: UsageSettings().policy,
                          cache: services.performanceReports,
                          billingCache: BillingCache(read: { [services] in services.billingByProject[$0] },
                                                     write: { [services] in services.billingByProject[$0] = $1 }),
                          refresh: refresh)
    }
}

/// Pure presentation of a loader phase (also used by previews).
struct PerformancePhaseView: View {
    let phase: PerformanceLoader.Phase
    let project: FirebaseProject
    let app: ProjectApp
    var refreshError: GoogleAPIError?
    var policy = UsageSettings().policy
    var reload: () async -> Void = {}
    var decline: () -> Void = {}
    var review: () -> Void = {}

    @State private var showUsage = false

    var body: some View {
        content
            .sheet(isPresented: confirmationPresented) {
                if case let .needsConfirmation(decision, decisionPolicy, run) = phase {
                    CostConfirmationSheet(decision: decision, policy: decisionPolicy, run: run, cancel: decline)
                }
            }
            .sheet(isPresented: $showUsage) {
                NavigationStack {
                    UsageView(diagnosticsProject: project)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showUsage = false } }
                        }
                }
            }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .checking:
            ProgressView("Loading performance…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case .exportMissing:
            ExportSetupCard(projectID: project.id, checkAgain: retry)
        case .noTableForApp:
            ContentUnavailableView {
                Label("No Performance data for this app yet", systemImage: "speedometer")
            } description: {
                Text("BigQuery export is on, but there's no \(PerformanceQueries.tableName(for: app)) table yet. The first export can take up to 48 hours, and only apps that use the Performance Monitoring SDK are exported.")
            } actions: {
                Button("Check again", action: retry).buttonStyle(.bordered)
            }
        case let .needsConfirmation(decision, _, _):
            // Shown behind the cost sheet.
            ContentUnavailableView("Waiting for confirmation", systemImage: "dollarsign.circle",
                                   description: Text(CostCopy.overFreeTier(decision)))
        case let .blocked(decision):
            BlockedCard(decision: decision, policy: policy, openUsage: { showUsage = true },
                        review: review, retry: retry)
        case let .loaded(report, warning):
            PerformanceContent(report: report, warning: warning, policy: policy,
                               refreshError: refreshError, retry: retry)
                .refreshable { await reload() }
        case let .failed(error):
            ErrorStateView(error: error, feature: ProjectSection.performance.feature, retry: retry)
        }
    }

    private var confirmationPresented: Binding<Bool> {
        Binding(get: {
            if case .needsConfirmation = phase { true } else { false }
        }, set: { presented in
            if !presented { decline() }
        })
    }

    private func retry() { Task { await reload() } }
}

// MARK: - Copy

enum CostCopy {
    /// "This month: X of 1 TiB free BigQuery usage (Y%). Totals count only this app's queries."
    static func banner(fraction: Double, policy: CostPolicy) -> String {
        let used = Int64((fraction * Double(policy.freeTierBytes)).rounded())
        return "This month: \(PerformanceFormat.bytes(used)) of \(PerformanceFormat.bytes(policy.freeTierBytes)) free BigQuery usage (\(PerformanceFormat.percent(fraction))). Totals count only this app's queries."
    }

    static func overFreeTier(_ decision: CostDecision) -> String {
        guard case let .needsConfirmation(usd, _) = decision else { return "" }
        return "These queries would go past this month's free 1 TiB of BigQuery usage. Estimated cost: \(PerformanceFormat.usd(usd))."
    }

    /// Decimal units, matching the 1 GB / 10 GB / 100 GB per-query limit choices.
    static func decimalBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal)
    }
}

// MARK: - Cards

private struct ExportSetupCard: View {
    let projectID: String
    let checkAgain: () -> Void

    private var consoleURL: URL? {
        URL(string: "https://console.firebase.google.com/project/\(projectID)/settings/integrations/bigquery")
    }

    var body: some View {
        ContentUnavailableView {
            Label("Performance data needs BigQuery export", systemImage: "square.stack.3d.up")
        } description: {
            VStack(spacing: 8) {
                Text("Turn it on in Firebase console → Project settings → Integrations → BigQuery, and include Performance Monitoring.")
                Text("Data only starts from the day it's turned on, and the first export can take up to 48 hours. Projects without billing use the free BigQuery sandbox.")
                    .font(.footnote)
            }
        } actions: {
            if let consoleURL {
                Link(destination: consoleURL) { Text("Open Firebase console") }
                    .buttonStyle(.borderedProminent)
            }
            Button("Check again", action: checkAgain).buttonStyle(.bordered)
        }
    }
}

private struct BlockedCard: View {
    let decision: CostDecision
    let policy: CostPolicy
    let openUsage: () -> Void
    let review: () -> Void
    let retry: () -> Void

    var body: some View {
        switch decision {
        case let .blockedOverPerQueryLimit(estimated, limit):
            ContentUnavailableView {
                Label("Query too large to run", systemImage: "hand.raised")
            } description: {
                Text("One Performance query would scan about \(CostCopy.decimalBytes(estimated)), more than this app's per-query limit of \(CostCopy.decimalBytes(limit)). The queries weren't run, so nothing was billed. Try a shorter date range, or raise the limit in Usage settings.")
            } actions: {
                Button("Usage settings", action: openUsage).buttonStyle(.borderedProminent)
                Button("Try again", action: retry).buttonStyle(.bordered)
            }
        case .sandboxLimitReached:
            ContentUnavailableView {
                Label("Free BigQuery limit reached", systemImage: "hourglass")
            } description: {
                Text("This project uses the BigQuery sandbox, which allows \(PerformanceFormat.bytes(policy.freeTierBytes)) of queries a month. These queries would go past it, so BigQuery would refuse them. Usage resets on the 1st of the month (Pacific time).")
            } actions: {
                Button("Usage settings", action: openUsage).buttonStyle(.bordered)
            }
        case .needsConfirmation:
            ContentUnavailableView {
                Label("Queries not run", systemImage: "dollarsign.circle")
            } description: {
                Text(CostCopy.overFreeTier(decision))
            } actions: {
                Button("Review cost", action: review).buttonStyle(.borderedProminent)
            }
        case .proceed, .proceedWithWarning:
            EmptyView()
        }
    }
}

/// Asks before a load that would go past the free tier on a billed (or possibly billed) account.
struct CostConfirmationSheet: View {
    let decision: CostDecision
    let policy: CostPolicy
    let run: () -> Void
    let cancel: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                Text("Run anyway?").font(.title2.bold())
                Text("These Performance queries would take this month's BigQuery usage past the free \(PerformanceFormat.bytes(policy.freeTierBytes)). Google bills the part over the free tier to the project's billing account.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                if case let .needsConfirmation(usd, fraction) = decision {
                    VStack(spacing: 4) {
                        Text("Estimated cost").font(.subheadline).foregroundStyle(.secondary)
                        Text(PerformanceFormat.usd(usd)).font(.largeTitle.bold()).monospacedDigit()
                        Text("Free tier used after these queries: \(PerformanceFormat.percent(fraction))")
                            .font(.subheadline).monospacedDigit()
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .combine)
                }
                Text("Estimated from BigQuery size checks at \(PerformanceFormat.usd(policy.pricePerTiB)) per TiB. Totals count only this app's queries.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    Button(action: run) {
                        Text("Run anyway").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button(role: .cancel, action: cancel) {
                        Text("Cancel").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .controlSize(.large)
            }
            .padding(24)
        }
        .presentationDetents([.large])
    }
}

// MARK: - Report

/// Pure presentation of a loaded report (also used by previews).
struct PerformanceContent: View {
    let report: PerformanceReport
    var warning: CostDecision?
    var policy = CostPolicy()
    var refreshError: GoogleAPIError?
    var retry: () -> Void = {}

    var body: some View {
        List {
            if let refreshError {
                RefreshErrorBanner(error: refreshError, retry: retry).listRowInsets(EdgeInsets())
            }
            if let fraction = warning?.usedFractionAfter {
                Section { CostBanner(message: CostCopy.banner(fraction: fraction, policy: policy), over: fraction > 1) }
            }
            if report.isEmpty {
                Section {
                    ContentUnavailableView("No performance data in this period", systemImage: "speedometer",
                                           description: Text("The BigQuery export has no traces or network requests for the selected range."))
                }
            } else {
                Section("App start") {
                    if report.appStart.isEmpty {
                        Text("No app start traces in this period").foregroundStyle(.secondary)
                    } else {
                        AppStartChart(days: report.appStart)
                    }
                }
                Section("Network requests") {
                    if report.network.isEmpty {
                        Text("No network requests in this period").foregroundStyle(.secondary)
                    }
                    ForEach(report.network) { NetworkRow(item: $0) }
                }
                Section("Screen rendering") {
                    if report.screens.isEmpty {
                        Text("No screen traces in this period").foregroundStyle(.secondary)
                    }
                    ForEach(report.screens) { ScreenRow(item: $0) }
                }
                Section("Custom traces") {
                    if report.customTraces.isEmpty {
                        Text("No custom traces in this period").foregroundStyle(.secondary)
                    }
                    ForEach(report.customTraces) { TraceRow(item: $0) }
                }
            }
            Section {
            } footer: {
                Text("This load scanned \(PerformanceFormat.bytes(report.bytesProcessed)) (billed as \(PerformanceFormat.bytes(report.bytesBilled)); BigQuery bills at least 10 MiB per query).")
            }
        }
    }
}

/// Free-tier warning row, shared by the Performance tab and the Usage screen.
struct CostBanner: View {
    let message: String
    let over: Bool

    var body: some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: over ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(over ? .red : .orange)
        }
        .font(.footnote)
    }
}

private struct AppStartChart: View {
    let days: [AppStartDay]

    private struct Point: Identifiable {
        let date: Date
        let series: String
        let ms: Double
        var id: String { "\(series)-\(date.timeIntervalSince1970)" }
    }

    private var points: [Point] {
        days.flatMap { day in
            [("p50", day.p50Micros), ("p90", day.p90Micros)].compactMap { series, micros in
                micros.map { Point(date: day.date, series: series, ms: Double($0) / 1000) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let latest = days.last {
                HStack(spacing: 16) {
                    LabeledValue(title: "p50", value: PerformanceFormat.duration(micros: latest.p50Micros))
                    LabeledValue(title: "p90", value: PerformanceFormat.duration(micros: latest.p90Micros))
                    LabeledValue(title: "Samples", value: days.reduce(0) { $0 + $1.samples }.formatted())
                }
            }
            Chart(points) { point in
                // Days are midnight UTC; labelling in UTC keeps each on its Pacific day.
                LineMark(x: .value("Day", point.date), y: .value("Milliseconds", point.ms))
                    .foregroundStyle(by: .value("Percentile", point.series))
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Day", point.date), y: .value("Milliseconds", point.ms))
                    .foregroundStyle(by: .value("Percentile", point.series))
                    .symbolSize(points.count > 40 ? 0 : 20)
            }
            .chartForegroundStyleScale(["p50": Color.accentColor, "p90": Color.orange])
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day())
                }
            }
            .chartYAxisLabel("ms")
            .frame(height: 200)
            .accessibilityLabel("App start time, p50 and p90 by day")
        }
        .padding(.vertical, 4)
    }
}

private struct LabeledValue: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

private struct NetworkRow: View {
    let item: NetworkPattern

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.pattern).font(.subheadline.monospaced()).lineLimit(2).truncationMode(.middle)
            HStack(spacing: 12) {
                Text("\(item.requests.formatted()) \(item.requests == 1 ? "request" : "requests")")
                Text("p50 \(PerformanceFormat.duration(micros: item.p50Micros))")
                Text("p90 \(PerformanceFormat.duration(micros: item.p90Micros))")
                Spacer(minLength: 0)
                if let rate = item.successRate {
                    Text("\(PerformanceFormat.percent(rate)) OK")
                        .fontWeight(.medium)
                        .foregroundStyle(rate >= 0.95 ? Color.green : rate >= 0.8 ? .orange : .red)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct ScreenRow: View {
    let item: ScreenRendering

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.displayName).font(.subheadline.weight(.medium)).lineLimit(1)
                Spacer()
                Text("\(item.count.formatted()) \(item.count == 1 ? "view" : "views")")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            HStack(spacing: 12) {
                RatioLabel(title: "Slow", ratio: item.slowFrameRatio, warnAt: 0.05)
                RatioLabel(title: "Frozen", ratio: item.frozenFrameRatio, warnAt: 0.001)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct RatioLabel: View {
    let title: String
    let ratio: Double?
    let warnAt: Double

    var body: some View {
        // Frozen frames are rare, so keep two decimals (0.04%) instead of rounding to 0%.
        let text = ratio.map { $0.formatted(.percent.precision(.fractionLength(0...2))) } ?? "—"
        Text("\(title) \(text)")
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle((ratio ?? 0) > warnAt ? Color.orange : .secondary)
    }
}

private struct TraceRow: View {
    let item: TraceDuration

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.name).font(.subheadline.weight(.medium)).lineLimit(1)
            HStack(spacing: 12) {
                Text("\(item.count.formatted()) \(item.count == 1 ? "trace" : "traces")")
                Text("p50 \(PerformanceFormat.duration(micros: item.p50Micros))")
                Text("p90 \(PerformanceFormat.duration(micros: item.p90Micros))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview("Performance") {
    NavigationStack {
        PerformanceContent(report: PreviewPerformanceData.report, warning: nil)
    }
    .environment(PreviewData.services())
}
#Preview("Performance, 80% warning") {
    NavigationStack {
        PerformanceContent(report: PreviewPerformanceData.report, warning: .proceedWithWarning(usedFractionAfter: 0.82))
    }
    .environment(PreviewData.services())
}
#Preview("Export missing") {
    PerformancePhaseView(phase: .exportMissing, project: PreviewData.projects[0], app: PreviewData.apps[0])
        .environment(PreviewData.services())
}
#Preview("Confirmation") {
    CostConfirmationSheet(decision: .needsConfirmation(estimatedCostUSD: Decimal(string: "0.07")!, usedFractionAfter: 1.01),
                          policy: CostPolicy(), run: {}, cancel: {})
}
#Preview("Over per-query limit") {
    PerformancePhaseView(phase: .blocked(.blockedOverPerQueryLimit(estimatedBytes: 14_000_000_000, limit: 10_000_000_000)),
                         project: PreviewData.projects[0], app: PreviewData.apps[0])
        .environment(PreviewData.services())
}
#endif
