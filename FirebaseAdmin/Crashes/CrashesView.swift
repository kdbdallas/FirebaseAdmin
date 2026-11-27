import SwiftUI

/// The Crashes section: top versions and devices strip, then the issues list.
struct CrashesView: View {
    let project: FirebaseProject
    let app: ProjectApp?
    let range: DateRangeOption
    let accountID: String

    @Environment(AppServices.self) private var services
    @State private var loader = CrashesLoader()

    private var key: CrashesKey? {
        app.map { CrashesKey(accountID: accountID, projectID: project.id, appID: $0.id, range: range) }
    }

    /// Every Crashlytics request uses the default quota mode.
    private var client: GoogleAPIClient {
        services.client(for: accountID, overrides: [.crashlytics: .oauthClientProject])
    }

    var body: some View {
        Group {
            if let app, let key {
                content(app: app, key: key)
                    .task(id: key) { await load(app: app, key: key) }
            } else {
                ContentUnavailableView("No apps", systemImage: "exclamationmark.octagon",
                                       description: Text("Add an app to this project to see crashes."))
            }
        }
    }

    @ViewBuilder private func content(app: ProjectApp, key: CrashesKey) -> some View {
        switch loader.summary.state {
        case .idle, .loading:
            ProgressView("Loading crashes…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error):
            ErrorStateView(error: error, feature: ProjectSection.crashes.feature) { Task { await load(app: app, key: key) } }
        case let .loaded(summary):
            CrashesContent(summary: summary, refreshError: loader.summary.refreshError,
                           retry: { Task { await load(app: app, key: key) } }) { issue in
                IssueDetailView(project: project, app: app, key: key, issue: issue)
            }
            .refreshable { await load(app: app, key: key) }
        }
    }

    private func load(app: ProjectApp, key: CrashesKey) async {
        await loader.load(client: client, key: key, projectNumber: project.number, app: app)
    }
}

/// Pure presentation of a loaded summary (also used by previews).
struct CrashesContent<Detail: View>: View {
    let summary: CrashSummary
    var refreshError: GoogleAPIError?
    var retry: () -> Void = {}
    @ViewBuilder let detail: (CrashIssue) -> Detail

    var body: some View {
        List {
            if let refreshError {
                RefreshErrorBanner(error: refreshError, retry: retry).listRowInsets(EdgeInsets())
            }
            if let crashFree = summary.crashFreeUsers {
                Section {
                    LabeledContent("Crash-free users") {
                        Text("\((crashFree / 100).formatted(.percent.precision(.fractionLength(0...2))))")
                            .monospacedDigit().fontWeight(.semibold)
                    }
                }
            }
            if !summary.versions.isEmpty || !summary.devices.isEmpty {
                Section {
                    BreakdownStrip(title: "Top versions", items: summary.versions)
                    BreakdownStrip(title: "Top devices", items: summary.devices)
                }
            }
            if summary.issues.isEmpty {
                Section {
                    ContentUnavailableView("No crashes in this period 🎉", systemImage: "checkmark.seal",
                                           description: Text("Crashlytics reported no issues for the selected range."))
                }
            } else {
                Section("Issues") {
                    ForEach(summary.issues) { issue in
                        NavigationLink { detail(issue) } label: { IssueRow(issue: issue) }
                    }
                }
            }
        }
    }
}

private struct BreakdownStrip: View {
    let title: String
    let items: [NamedCount]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { item in
                            HStack(spacing: 6) {
                                Text(item.name).lineLimit(1)
                                Text(item.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(.footnote)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.background.secondary, in: Capsule())
                        }
                    }
                }
            }
            .accessibilityElement(children: .combine)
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
        versions: [NamedCount(name: "4.2.0 (42)", count: 120), NamedCount(name: "4.1.0 (40)", count: 35)],
        devices: [NamedCount(name: "iPhone 15 Pro", count: 80), NamedCount(name: "iPad Pro", count: 40)],
        crashFreeUsers: 99.2)
}

#Preview("Crashes") {
    NavigationStack { CrashesContent(summary: .sample) { Text($0.title) } }
        .environment(PreviewData.services())
}
#Preview("Crashes, empty") {
    NavigationStack { CrashesContent(summary: CrashSummary(issues: [], versions: [], devices: [])) { Text($0.title) } }
        .environment(PreviewData.services())
}
#endif
