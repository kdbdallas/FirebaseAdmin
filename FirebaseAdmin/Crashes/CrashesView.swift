import SwiftUI

/// The Crashes section: version, device and OS filters above the issues list.
struct CrashesView: View {
    let project: FirebaseProject
    let app: ProjectApp?
    let range: DateRangeOption
    let accountID: String

    @Environment(AppServices.self) private var services
    @State private var loader = CrashesLoader()
    /// Lives as long as this section, so leaving Crashes or changing app or project drops it.
    @State private var filters = CrashFilterModel()

    private var query: CrashesQuery? {
        app.map {
            CrashesQuery(key: CrashesKey(accountID: accountID, projectID: project.id, appID: $0.id, range: range),
                         filters: filters.filters)
        }
    }

    /// Every Crashlytics request uses the default quota mode.
    private var client: GoogleAPIClient {
        services.client(for: accountID, overrides: [.crashlytics: .oauthClientProject])
    }

    var body: some View {
        Group {
            if let app, let query {
                // Right after a filter or range change the loader still holds the previous list,
                // which must not appear under the new selection.
                let isCurrent = loader.summary.key == query
                let state: LoadState<CrashSummary> = switch filters.deviceCoverage(for: query.key) {
                case .complete: isCurrent ? loader.summary.state : .loading
                case .pending: .loading
                case let .failed(error): .failed(error)
                }
                CrashesContent(state: state, filters: filters,
                               refreshError: isCurrent ? loader.summary.refreshError : nil,
                               retry: { Task { await load(app: app, query: query, force: true) } }) { issue in
                    IssueDetailView(project: project, app: app, query: query, issue: issue)
                }
                .refreshable { await load(app: app, query: query, force: true) }
                .task(id: query) { await load(app: app, query: query, force: false) }
            } else {
                ContentUnavailableView("No apps", systemImage: "exclamationmark.octagon",
                                       description: Text("Add an app to this project to see crashes."))
            }
        }
    }

    private func load(app: ProjectApp, query: CrashesQuery, force: Bool) async {
        let client = client
        async let issues: Void = loader.load(client: client, query: query, projectNumber: project.number, app: app)
        async let options: Void = filters.loadOptions(client: client, key: query.key, projectNumber: project.number,
                                                      app: app, force: force)
        _ = await (issues, options)
    }
}

/// Presentation of the filters and the issue list (also used by previews).
struct CrashesContent<Detail: View>: View {
    let state: LoadState<CrashSummary>
    let filters: CrashFilterModel
    var refreshError: GoogleAPIError?
    var retry: () -> Void = {}
    @ViewBuilder let detail: (CrashIssue) -> Detail

    @State private var moreRow: CrashFilterRow?

    private var isFiltered: Bool { !filters.filters.isEmpty }

    var body: some View {
        List {
            if let refreshError {
                RefreshErrorBanner(error: refreshError, retry: retry).listRowInsets(EdgeInsets())
            }
            if !isFiltered, let crashFree = state.value?.crashFreeUsers {
                Section {
                    LabeledContent("Crash-free users") {
                        Text("\((crashFree / 100).formatted(.percent.precision(.fractionLength(0...2))))")
                            .monospacedDigit().fontWeight(.semibold)
                    }
                }
            }
            CrashFilterRows(model: filters) { moreRow = $0 }
            issues
        }
        .sheet(item: $moreRow) { CrashFilterSheet(model: filters, row: $0) }
    }

    @ViewBuilder private var issues: some View {
        switch state {
        case .idle, .loading:
            Section { ProgressView("Loading crashes…").frame(maxWidth: .infinity) }
        case let .failed(error):
            Section {
                ErrorStateView(error: error, feature: ProjectSection.crashes.feature, retry: retry)
            }
        case let .loaded(summary):
            if !summary.issues.isEmpty {
                Section("Issues") {
                    ForEach(summary.issues) { issue in
                        NavigationLink { detail(issue) } label: { IssueRow(issue: issue) }
                    }
                }
            } else if isFiltered {
                Section {
                    ContentUnavailableView {
                        Label("No crashes match these filters", systemImage: "line.3.horizontal.decrease.circle")
                    } description: {
                        Text("Try removing a filter.")
                    } actions: {
                        Button("Clear") { filters.clear() }.buttonStyle(.bordered)
                    }
                }
            } else {
                Section {
                    ContentUnavailableView("No crashes in this period 🎉", systemImage: "checkmark.seal",
                                           description: Text("Crashlytics reported no issues for the selected range."))
                }
            }
        }
    }
}

struct ErrorTypeBadge: View {
    let type: CrashIssue.ErrorType

    private var color: Color {
        switch type {
        case .fatal: .red
        case .nonFatal: .orange
        case .anr: .purple
        case .unknown: .gray
        }
    }

    var body: some View {
        Text(type.label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15), in: Capsule())
    }
}

private struct IssueRow: View {
    let issue: CrashIssue

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                ErrorTypeBadge(type: issue.errorType)
                if let span = issue.versionSpan {
                    Text(span).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(issue.title).font(.subheadline.weight(.semibold)).lineLimit(3)
            if let subtitle = issue.subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 12) {
                Label("\(issue.eventsCount.formatted()) \(issue.eventsCount == 1 ? "event" : "events")", systemImage: "bolt.fill")
                Label("\(issue.impactedUsers.formatted()) \(issue.impactedUsers == 1 ? "user" : "users")", systemImage: "person.fill")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
extension CrashSummary {
    static let sample = CrashSummary(
        issues: [
            CrashIssue(id: "1", title: "SettingsView.swift - closure #1 in SettingsView.body.getter", subtitle: "EXC_BREAKPOINT",
                       errorType: .fatal, eventsCount: 124, impactedUsers: 48, firstSeenVersion: "4.1.0", lastSeenVersion: "4.2.0"),
            CrashIssue(id: "2", title: "NetworkClient.swift - NetworkClient.decode(_:)", subtitle: "DecodingError",
                       errorType: .nonFatal, eventsCount: 31, impactedUsers: 20, firstSeenVersion: "4.2.0", lastSeenVersion: "4.2.0"),
        ],
        crashFreeUsers: 99.2)
}

/// The list with the sample app's filter values loaded, optionally with a version selected.
private struct CrashesPreview: View {
    let summary: CrashSummary
    var selectedVersion: String?
    @State private var filters = CrashFilterModel()

    var body: some View {
        let services = PreviewData.services()
        NavigationStack {
            CrashesContent(state: .loaded(summary), filters: filters) { Text($0.title) }
        }
        .environment(services)
        .task {
            if let selectedVersion, filters.filters.isEmpty {
                filters.toggle(CrashFilterValue(label: selectedVersion, apiValues: [selectedVersion]), in: .versions)
            }
            await filters.loadOptions(client: services.client(for: PreviewData.accounts[0].id),
                                      key: CrashesKey(accountID: PreviewData.accounts[0].id,
                                                      projectID: PreviewData.projects[0].id,
                                                      appID: PreviewData.apps[0].id, range: .last28),
                                      projectNumber: PreviewData.projects[0].number, app: PreviewData.apps[0])
        }
    }
}

#Preview("Crashes") { CrashesPreview(summary: .sample) }
#Preview("Crashes, filtered") { CrashesPreview(summary: .sample, selectedVersion: "1.0 (42)") }
#Preview("Crashes, filtered, none") {
    CrashesPreview(summary: CrashSummary(issues: []), selectedVersion: "1.0 (42)")
}
#Preview("Crashes, empty") { CrashesPreview(summary: CrashSummary(issues: [])) }
#endif
