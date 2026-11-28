import Charts
import SwiftUI

/// The Analytics section: KPI tiles, daily active users, and top lists for one GA4 property.
struct AnalyticsView: View {
    let project: FirebaseProject
    let apps: [ProjectApp]
    let range: DateRangeOption
    let accountID: String

    @Environment(AppServices.self) private var services
    @State private var loader = AnalyticsLoader()
    @State private var streamID: String?

    private var linkKey: AppListKey { AppListKey(accountID: accountID, projectID: project.id) }

    private var link: AnalyticsLink? {
        if case let .loaded(link) = loader.link.state { link } else { nil }
    }

    /// The overview to load; nil until the link is known, so nothing loads for an unlinked project.
    private var overviewKey: AnalyticsKey? {
        link.map { AnalyticsKey(propertyID: $0.propertyID, range: range, streamID: streamID) }
    }

    var body: some View {
        content
            .task(id: linkKey) { await loadLink() }
            .task(id: overviewKey) { await loadOverviewIfNeeded() }
    }

    @ViewBuilder private var content: some View {
        switch loader.link.state {
        case .idle, .loading:
            ProgressView("Loading Analytics…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error):
            ErrorStateView(error: error, feature: ProjectSection.analytics.feature) { Task { await loadLink() } }
        case let .loaded(link):
            if let link {
                // The stream picker sits above the state switch so a failed or loading stream can
                // always be changed, including back to "All streams".
                VStack(spacing: 0) {
                    StreamPicker(streams: streamChoices(link), streamID: $streamID)
                    overviewContent(link)
                }
            } else {
                ContentUnavailableView("Analytics isn't linked for this project", systemImage: "chart.xyaxis.line",
                                       description: Text("Link a Google Analytics property in the Firebase console to see usage here."))
            }
        }
    }

    @ViewBuilder private func overviewContent(_ link: AnalyticsLink) -> some View {
        switch loader.overview.state {
        case .idle, .loading:
            ProgressView("Loading Analytics…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error):
            ErrorStateView(error: error, feature: ProjectSection.analytics.feature) { Task { await loadOverview() } }
        case let .loaded(overview):
            AnalyticsContent(overview: overview, refreshError: loader.overview.refreshError,
                             retry: { Task { await loadOverview() } }) { subject in
                // The overview on screen was loaded for `loader.overview.key`, not necessarily the
                // selection being loaded, so the detail uses that one.
                if let key = loader.overview.key {
                    BreakdownView(context: drillContext(key, link: link), subject: subject, accountID: accountID)
                }
            }
            .refreshable {
                await loadLink()
                await loadOverview()
            }
        }
    }

    private func streamChoices(_ link: AnalyticsLink) -> [StreamChoice] {
        let names = link.streams.map { stream in apps.first { $0.id == stream.appID }?.displayName }
        return link.streams.enumerated().map { index, stream in
            let app = apps.first { $0.id == stream.appID }
            var label = names[index] ?? stream.streamID
            // Two apps can share a display name (iOS and Android); tell them apart by platform.
            if let app, names.filter({ $0 == app.displayName }).count > 1 { label += " (\(app.platform.label))" }
            return StreamChoice(id: stream.streamID, label: label)
        }
    }

    private func loadLink() async {
        await loader.loadLink(client: services.client(for: accountID), key: linkKey)
    }

    private func loadOverview() async {
        guard let key = overviewKey else { return }
        await loader.loadOverview(client: services.client(for: accountID), key: key, projectID: project.id,
                                  projectName: project.displayName, quotaBoard: services.quotaBoard)
    }

    private func loadOverviewIfNeeded() async {
        guard let key = overviewKey else { return }
        await loader.loadOverviewIfNeeded(client: services.client(for: accountID), key: key, projectID: project.id,
                                          projectName: project.displayName, quotaBoard: services.quotaBoard)
    }

    private func drillContext(_ key: AnalyticsKey, link: AnalyticsLink) -> DrillContext {
        let label = streamChoices(link).first { $0.id == key.streamID }?.label
        return DrillContext(propertyID: key.propertyID, projectID: project.id, projectName: project.displayName,
                            range: key.range, streamID: key.streamID,
                            streamLabel: key.streamID == nil ? "All streams" : label ?? "Stream \(key.streamID ?? "")")
    }
}

struct StreamChoice: Identifiable, Hashable {
    let id: String
    let label: String
}

/// "All streams" plus one entry per data stream.
struct StreamPicker: View {
    let streams: [StreamChoice]
    @Binding var streamID: String?

    var body: some View {
        if !streams.isEmpty {
            HStack {
                Text("Stream")
                Spacer()
                Picker("Stream", selection: $streamID) {
                    Text("All streams").tag(String?.none)
                    ForEach(streams) { Text($0.label).tag(Optional($0.id)) }
                }
                .labelsHidden()
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
            .background(.bar)
        }
    }
}

/// Pure presentation of a loaded overview (also used by previews).
struct AnalyticsContent<Detail: View>: View {
    let overview: AnalyticsOverview
    var refreshError: GoogleAPIError?
    var retry: () -> Void = {}
    @ViewBuilder let detail: (DrillSubject) -> Detail

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12)]

    var body: some View {
        List {
            if let refreshError {
                RefreshErrorBanner(error: refreshError, retry: retry)
                    .listRowInsets(EdgeInsets())
            }
            if let message = overview.quota?.warningMessage {
                Section { QuotaBanner(message: message) }
            }
            Section {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(overview.kpis) { KPITile(kpi: $0) }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                .listRowBackground(Color.clear)
            }
            Section("Daily active users") {
                if overview.dailyActiveUsers.isEmpty {
                    Text("No data for this period").foregroundStyle(.secondary)
                } else {
                    DailyUsersChart(points: overview.dailyActiveUsers)
                }
            }
            CountSection(title: "Top events", kind: .event, counts: overview.topEvents, detail: detail)
            CountSection(title: "Platforms", kind: .platform, counts: overview.platforms, detail: detail)
            CountSection(title: "App versions", kind: .appVersion, counts: overview.appVersions, detail: detail)
            CountSection(title: "Countries", kind: .country, counts: overview.countries, detail: detail)
        }
    }
}

struct QuotaBanner: View {
    let message: String

    var body: some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.footnote)
    }
}

private struct KPITile: View {
    let kpi: KPI

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(kpi.title).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            Text(Self.format(kpi)).font(.title2.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            changeLabel
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var changeLabel: some View {
        if let change = kpi.change {
            let up = change >= 0
            Text("\(up ? "▲" : "▼") \(abs(change).formatted(.percent.precision(.fractionLength(0))))")
                .font(.footnote.weight(.medium))
                .foregroundStyle(up ? Color.green : Color.red)
                .accessibilityLabel("\(up ? "Up" : "Down") \(abs(change).formatted(.percent.precision(.fractionLength(0)))) from previous period")
        } else {
            Text("No comparison").font(.footnote).foregroundStyle(.secondary)
        }
    }

    static func format(_ kpi: KPI) -> String {
        if kpi.id == "avgEngagement" {
            let seconds = Int(kpi.value.rounded())
            return seconds >= 60 ? "\(seconds / 60)m \(seconds % 60)s" : "\(seconds)s"
        }
        return kpi.value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

private struct DailyUsersChart: View {
    let points: [DailyPoint]

    var body: some View {
        Chart(points) { point in
            // Points are midnight UTC; plotting them as plain dates (not day-bucketed) and labelling
            // in UTC keeps each point on its Analytics day in every time zone.
            LineMark(x: .value("Date", point.date), y: .value("Active users", point.value))
                .interpolationMethod(.monotone)
            AreaMark(x: .value("Date", point.date), y: .value("Active users", point.value))
                .foregroundStyle(.tint.opacity(0.12))
                .interpolationMethod(.monotone)
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine()
                AxisValueLabel(format: Date.FormatStyle(timeZone: .gmt).month(.abbreviated).day())
            }
        }
        .frame(height: 180)
        .padding(.vertical, 4)
        .accessibilityLabel("Daily active users")
    }
}

private struct CountSection<Detail: View>: View {
    let title: String
    let kind: DrillKind
    let counts: [NamedCount]
    let detail: (DrillSubject) -> Detail

    var body: some View {
        Section(title) {
            if counts.isEmpty {
                Text("No data for this period").foregroundStyle(.secondary)
            } else {
                ForEach(counts) { item in
                    NavigationLink {
                        detail(DrillSubject(kind: kind, name: item.name, total: item.count))
                    } label: {
                        LabeledContent {
                            Text(item.count.formatted()).monospacedDigit()
                        } label: {
                            Text(item.name).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

#if DEBUG
extension AnalyticsOverview {
    private static var sampleDaily: [DailyPoint] {
        let start: Double = 1_792_800_000 // a UTC midnight in late October 2026
        return (0..<28).map { (day: Int) -> DailyPoint in
            let weekend = day % 7 > 4
            let value: Int = 400 + (day * 37) % 150 + (weekend ? -80 : 60)
            return DailyPoint(date: Date(timeIntervalSince1970: start + Double(day) * 86_400), value: value)
        }
    }

    static let sample = AnalyticsOverview(
        kpis: [
            KPI(id: "activeUsers", title: "Active users", value: 12_840, previous: 11_200),
            KPI(id: "newUsers", title: "New users", value: 2_310, previous: 2_900),
            KPI(id: "sessions", title: "Sessions", value: 41_020, previous: 39_500),
            KPI(id: "avgEngagement", title: "Avg. engagement time", value: 95, previous: 95),
            KPI(id: "eventCount", title: "Events", value: 1_204_000, previous: nil),
        ],
        dailyActiveUsers: sampleDaily,
        topEvents: [NamedCount(name: "screen_view", count: 482_100), NamedCount(name: "session_start", count: 41_020),
                    NamedCount(name: "notification_open", count: 9_804), NamedCount(name: "first_open", count: 2_310)],
        platforms: [NamedCount(name: "iOS", count: 8_100), NamedCount(name: "Android", count: 4_740)],
        appVersions: [NamedCount(name: "4.2.0", count: 7_300), NamedCount(name: "4.1.2", count: 3_100),
                      NamedCount(name: "4.1.0", count: 1_200)],
        countries: [NamedCount(name: "United States", count: 9_020), NamedCount(name: "Canada", count: 1_340),
                    NamedCount(name: "United Kingdom", count: 790)],
        quota: PropertyQuota(tokensPerDay: .init(consumed: 170_000, remaining: 30_000), tokensPerHour: nil))
}

private struct AnalyticsContentPreview: View {
    let overview: AnalyticsOverview
    @State private var stream: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StreamPicker(streams: [StreamChoice(id: "1", label: "Northwind (iOS)"), StreamChoice(id: "2", label: "Northwind (Android)")],
                             streamID: $stream)
                AnalyticsContent(overview: overview) { Text($0.name) }
            }
                .navigationTitle("Analytics")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}

#Preview("Analytics, quota low") { AnalyticsContentPreview(overview: .sample) }
#Preview("Analytics, empty") {
    AnalyticsContentPreview(overview: AnalyticsOverview(kpis: AnalyticsService.kpis(from: RunReportResponse(rows: nil, propertyQuota: nil)),
                                                        dailyActiveUsers: [], topEvents: [], platforms: [],
                                                        appVersions: [], countries: [], quota: nil))
}
#endif
