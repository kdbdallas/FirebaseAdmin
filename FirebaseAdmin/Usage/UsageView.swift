import SwiftData
import SwiftUI

/// This app's own BigQuery bytes (from the ledger), Analytics quota, cost settings and Diagnostics.
struct UsageView: View {
    /// The project Diagnostics checks: the one selected in the sidebar (or the one on screen).
    var diagnosticsProject: FirebaseProject?

    @Environment(AppServices.self) private var services
    @Query private var entries: [UsageEntry]
    @State private var priceText = ""
    @State private var priceInvalid = false
    @State private var maxBytes: Int64 = UsageSettings().maxBytesBilledPerQuery
    private let settings = UsageSettings()

    static let limitChoices: [Int64] = [1_000_000_000, 10_000_000_000, 100_000_000_000]
    static let footnote = "Totals count only this app's queries."

    private var policy: CostPolicy {
        CostPolicy(pricePerTiB: PriceInput.parse(priceText) ?? settings.pricePerTiB, maxBytesBilledPerQuery: maxBytes)
    }

    private var summary: UsageSummary {
        UsageSummary.make(entries: entries, monthKey: UsageLedger.monthKey(for: .now), policy: policy)
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
                #if DEBUG
                // `-UsageScrollToEnd` (Debug only) scrolls to the bottom, for screenshots.
                .onAppear {
                    if ProcessInfo.processInfo.arguments.contains("-UsageScrollToEnd") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo("end", anchor: .bottom) }
                    }
                }
                #endif
        }
    }

    private var list: some View {
        List {
            monthSection
            projectsSection
            quotaSection
            settingsSection
            Section("Diagnostics") {
                if let diagnosticsProject {
                    NavigationLink("Run diagnostics for \(diagnosticsProject.displayName)") {
                        DiagnosticsView(project: diagnosticsProject)
                    }
                } else {
                    Text("Select a project to run diagnostics.").foregroundStyle(.secondary)
                }
            }
            .id("end")
        }
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { priceText = Self.format(settings.pricePerTiB) }
    }

    // MARK: - Sections

    private var monthSection: some View {
        let summary = summary
        return Section {
            if let warning = summary.warning, let message = summary.warningMessage(policy: policy) {
                CostBanner(message: message, over: warning.fractionOfFree > 1)
            }
            if summary.rows.isEmpty {
                Text("No BigQuery usage recorded this month.").foregroundStyle(.secondary)
            }
            ForEach(summary.rows) { LedgerRowView(row: $0) }
        } header: {
            Text("This month (Pacific time)")
        } footer: {
            Text(Self.footnote)
        }
    }

    private var projectsSection: some View {
        Section("Projects") {
            let statuses = services.billingByProject.sorted { $0.key < $1.key }
            if statuses.isEmpty {
                Text("Billing status appears here for projects you open this session.").foregroundStyle(.secondary)
            }
            ForEach(statuses, id: \.key) { projectID, status in
                LabeledContent(projectID, value: Self.describe(status))
            }
        }
    }

    private var quotaSection: some View {
        Section("Analytics quota") {
            let properties = services.quotaBoard.byProperty.sorted { $0.value.projectName < $1.value.projectName }
            if properties.isEmpty {
                Text("Open a project's Analytics to see its quota.").foregroundStyle(.secondary)
            }
            ForEach(properties, id: \.key) { _, value in
                VStack(alignment: .leading, spacing: 4) {
                    Text(value.projectName).font(.headline)
                    HStack {
                        QuotaFigure(title: "Daily", status: value.quota.tokensPerDay)
                        Spacer()
                        QuotaFigure(title: "Hourly", status: value.quota.tokensPerHour)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var settingsSection: some View {
        Section {
            HStack {
                Text("Price per TiB (USD)")
                Spacer()
                TextField("6.25", text: $priceText)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 100)
                    .onChange(of: priceText) { _, text in
                        // A rejected value leaves the last valid price stored.
                        if let price = PriceInput.parse(text) {
                            priceInvalid = false
                            settings.pricePerTiB = price
                        } else {
                            priceInvalid = true
                        }
                    }
            }
            Picker("Per-query limit", selection: $maxBytes) {
                ForEach(limitOptions, id: \.self) { Text(Self.limitLabel($0)).tag($0) }
            }
            .onChange(of: maxBytes) { _, value in settings.maxBytesBilledPerQuery = value }
        } header: {
            Text("Settings")
        } footer: {
            if priceInvalid {
                Text("Enter a number that is zero or more. The last valid price stays in use.").foregroundStyle(.red)
            } else {
                Text("A query that would bill more than the per-query limit is rejected.")
            }
        }
    }

    private var limitOptions: [Int64] {
        Self.limitChoices.contains(maxBytes) ? Self.limitChoices : (Self.limitChoices + [maxBytes]).sorted()
    }

    // MARK: - Helpers

    static func format(_ price: Decimal) -> String { "\(price)" }

    static func limitLabel(_ bytes: Int64) -> String { "\(bytes / 1_000_000_000) GB" }

    static func describe(_ status: BillingStatus) -> String {
        switch status {
        case let .billed(accountID): "Billing account \(accountID.prefix(6))…"
        case .noBilling: "No billing (sandbox)"
        case .unknown: "Billing unknown"
        }
    }
}

private struct LedgerRowView: View {
    let row: UsageSummary.Row

    private var percent: Int { Int((row.fractionOfFree * 100).rounded(.down)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(row.label).font(.headline).lineLimit(2)
                Spacer()
                Text("\(percent)%").monospacedDigit().foregroundStyle(tint)
            }
            Gauge(value: min(row.fractionOfFree, 1)) { EmptyView() }
                .tint(tint)
            HStack {
                Text(PerformanceFormat.bytes(row.bytes))
                Text("of 1 TiB free").foregroundStyle(.secondary)
                Spacer()
                Text(row.isSandbox ? "$0 (sandbox)" : row.estimatedCostUSD.formatted(.currency(code: "USD")))
                    .fontWeight(row.estimatedCostUSD > 0 ? .semibold : .regular)
                    .foregroundStyle(row.estimatedCostUSD > 0 ? .red : .secondary)
            }
            .font(.footnote)
            if row.isSandbox {
                Text("Queries stop at the limit; a sandbox project is never billed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var tint: Color {
        row.fractionOfFree > 1 ? .red : row.fractionOfFree >= CostPolicy().warnFraction ? .orange : .green
    }
}

private struct QuotaFigure: View {
    let title: String
    let status: PropertyQuota.Status?

    private var fraction: Double? { status?.remainingFraction }
    private var isLow: Bool { (fraction ?? 1) < 0.20 }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let fraction {
                Text("\(Int((fraction * 100).rounded(.down)))% left" + (isLow ? " (low)" : ""))
                    .monospacedDigit()
                    .fontWeight(isLow ? .semibold : .regular)
                    .foregroundStyle(isLow ? .red : .primary)
            } else {
                Text("No data").foregroundStyle(.secondary)
            }
        }
    }
}

#if DEBUG
#Preview("Usage") {
    NavigationStack { UsageView(diagnosticsProject: PreviewData.projects[0]) }
        .environment(PreviewData.services())
        .modelContainer(PreviewData.container())
}
#endif
