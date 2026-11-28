import SwiftUI

/// One issue: counts, versions and the latest event's stack trace.
struct IssueDetailView: View {
    let project: FirebaseProject
    let app: ProjectApp
    let query: CrashesQuery
    let issue: CrashIssue

    @Environment(AppServices.self) private var services
    @State private var loader = IssueDetailLoader()

    private var detailKey: IssueDetailKey { IssueDetailKey(query: query, issueID: issue.id) }

    var body: some View {
        IssueDetailContent(issue: issue, eventState: loader.detail.state, refreshError: loader.detail.refreshError,
                           filterSummary: query.filters.isEmpty ? nil : query.filters.summary) {
            Task { await load() }
        }
        .task(id: detailKey) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let client = services.client(for: query.key.accountID, overrides: [.crashlytics: .oauthClientProject])
        await loader.load(client: client, key: detailKey, projectNumber: project.number,
                          appID: app.id, sampleEvent: issue.sampleEvent)
    }
}

/// Pure presentation (also used by previews).
struct IssueDetailContent: View {
    let issue: CrashIssue
    let eventState: LoadState<IssueDetail>
    var refreshError: GoogleAPIError?
    /// The filters the counts and latest event are limited to, when any.
    var filterSummary: String?
    var retry: () -> Void = {}

    var body: some View {
        List {
            if let refreshError {
                RefreshErrorBanner(error: refreshError, retry: retry).listRowInsets(EdgeInsets())
            }
            if let filterSummary {
                Section {
                    Label("Filtered to \(filterSummary)", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.footnote)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    ErrorTypeBadge(type: issue.errorType)
                    Text(issue.title).font(.headline)
                    if let subtitle = issue.subtitle { Text(subtitle).foregroundStyle(.secondary) }
                }
                LabeledContent("Events", value: issue.eventsCount.formatted())
                LabeledContent("Impacted users", value: issue.impactedUsers.formatted())
                if let span = issue.versionSpan { LabeledContent("Versions", value: span) }
            }
            if case let .loaded(detail) = eventState, !detail.versions.isEmpty {
                Section("Affected versions") {
                    ForEach(detail.versions) { item in
                        LabeledContent(item.name, value: "\(item.count.formatted()) \(item.count == 1 ? "event" : "events")")
                    }
                }
            }
            Section("Latest event") { eventContent }
        }
        .navigationTitle("Issue")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var eventContent: some View {
        switch eventState {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity)
        case let .failed(error):
            Label(ErrorPresentation(error, accountEmail: "this account").title, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
            Button("Retry", action: retry)
        case let .loaded(detail):
            if let event = detail.event {
                if let time = event.eventTime { LabeledContent("Time", value: time.formatted(date: .abbreviated, time: .shortened)) }
                if let version = event.appVersion { LabeledContent("App version", value: version) }
                if let device = event.device { LabeledContent("Device", value: device) }
                if let os = event.osVersion { LabeledContent("OS", value: os) }
                if event.stackTrace.isEmpty {
                    Text("This event has no stack trace.").foregroundStyle(.secondary)
                } else {
                    StackTraceView(text: event.stackTrace)
                }
            } else {
                Text(filterSummary == nil ? "No event available for this period." : "No event matches these filters")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct StackTraceView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                UIPasteboard.general.string = text
            } label: {
                Label("Copy stack trace", systemImage: "doc.on.doc")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            ScrollView(.horizontal) {
                Text(text)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
    }
}

#if DEBUG
#Preview("Issue detail") {
    NavigationStack {
        IssueDetailContent(
            issue: CrashSummary.sample.issues[0],
            eventState: .loaded(IssueDetail(event: CrashEvent(eventTime: .now, appVersion: "4.2.0 (42)", device: "iPhone 15 Pro", osVersion: "iOS (18.1)",
                                           stackTrace: "Crashed: com.apple.main-thread\nclosure #1 — SettingsView.swift:17\nButtonAction.callAsFunction — SwiftUI"),
                                          versions: [NamedCount(name: "4.2.0 (42)", count: 100), NamedCount(name: "4.1.0 (40)", count: 24)])))
    }
    .environment(PreviewData.services())
}
#endif
