import OSLog
import SwiftData
import SwiftUI

enum ProjectSection: String, CaseIterable, Identifiable {
    case analytics, performance, crashes, messaging, remoteConfig

    var id: String { rawValue }

    var label: String {
        switch self {
        case .analytics: "Analytics"
        case .performance: "Performance"
        case .crashes: "Crashes"
        case .messaging: "Messaging"
        case .remoteConfig: "Remote Config"
        }
    }

    var systemImage: String {
        switch self {
        case .analytics: "chart.xyaxis.line"
        case .performance: "speedometer"
        case .crashes: "exclamationmark.octagon"
        case .messaging: "paperplane"
        case .remoteConfig: "slider.horizontal.3"
        }
    }

    /// What the section reads, as named in the no-access (403) message.
    var feature: String {
        switch self {
        case .analytics: "Analytics"
        case .performance: "Performance data in BigQuery"
        case .crashes: "Crashlytics"
        case .messaging: "Cloud Messaging"
        case .remoteConfig: "Remote Config"
        }
    }

    /// Sections that read the shared date range (Messaging and Remote Config don't).
    var usesDateRange: Bool { self != .messaging && self != .remoteConfig }
    /// Sections that use the shared app picker. Messaging and Remote Config work per project; Analytics has its own
    /// stream picker because GA4 reports per data stream.
    var usesApp: Bool { self != .messaging && self != .remoteConfig && self != .analytics }
}

/// The selected project: a scrolling section chip row, the shared date range and app picker, and
/// the section body. The last section is remembered per project in `RecentProject.lastSection`.
struct ProjectDetailView: View {
    let project: FirebaseProject

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var context
    @AppStorage("dateRange") private var rangeRaw = DateRangeOption.last28.rawValue
    @State private var section: ProjectSection = .analytics
    @State private var apps = LoadCoordinator<AppListKey, [ProjectApp]>()
    @State private var selectedAppID: String?
    /// Outlives the section views, so a Messaging draft survives switching sections.
    @State private var messaging = MessagingModelCache()
    @State private var remoteConfig = RemoteConfigModelCache()

    init(project: FirebaseProject) {
        self.project = project
    }

    private var accountID: String? { services.accounts.activeAccountID }
    private var range: DateRangeOption { DateRangeOption(rawValue: rangeRaw) ?? .last28 }

    var body: some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                SectionChipRow(selection: $section)
                    .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(project.displayName)
            .navigationSubtitle(project.id)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if section.usesApp, let list = apps.state.value, list.count > 1 {
                    ToolbarItem(placement: .primaryAction) {
                        AppPicker(apps: list, selection: appSelection(in: list))
                    }
                }
                if section.usesDateRange {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Picker("Date range", selection: $rangeRaw) {
                                ForEach(DateRangeOption.allCases) { Text($0.label).tag($0.rawValue) }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Text("\(range.days) days")
                        }
                        .fixedSize()
                        .accessibilityLabel("Date range")
                        .accessibilityValue(range.label)
                    }
                }
            }
            .task(id: accountID.map { AppListKey(accountID: $0, projectID: project.id) }) {
                await loadApps()
            }
            .task(id: accountID.map { AppListKey(accountID: $0, projectID: project.id) }) {
                guard let accountID else { return }
                await services.loadBilling(projectID: project.id, accountID: accountID)
            }
            .onAppear(perform: upsertRecent)
            .onChange(of: section) { _, new in saveSection(new) }
    }

    @ViewBuilder private var content: some View {
        if let accountID {
            switch apps.state {
            case .idle, .loading:
                ProgressView("Loading apps…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                ErrorStateView(error: error, feature: "this project's apps") { Task { await loadApps() } }
            case .loaded(let list):
                sectionBody(app: selectedApp(in: list), accountID: accountID)
                    // Defense in depth for Tasks 9–12: a section's state never outlives its
                    // account, project or app. Range changes are handled by each loader's key.
                    .id(SectionIdentity(accountID: accountID, projectID: project.id, appID: selectedApp(in: list)?.id))
                    .safeAreaInset(edge: .top, spacing: 0) {
                        // A failed app-list refresh keeps the section; it only shows this notice.
                        if let error = apps.refreshError {
                            RefreshErrorBanner(error: error) { Task { await loadApps() } }
                                .background(.bar)
                        }
                    }
            }
        } else {
            ContentUnavailableView("No account", systemImage: "person.crop.circle.badge.questionmark",
                                   description: Text("Add a Google account to open this project."))
        }
    }

    @ViewBuilder private func sectionBody(app: ProjectApp?, accountID: String) -> some View {
        switch section {
        case .analytics:
            AnalyticsView(project: project, apps: apps.state.value ?? [], range: range, accountID: accountID)
        case .performance:
            PerformanceView(project: project, app: app, range: range, accountID: accountID)
        case .crashes:
            CrashesView(project: project, app: app, range: range, accountID: accountID)
        case .messaging:
            MessagingSectionView(project: project, accountID: accountID, cache: messaging)
        case .remoteConfig:
            RemoteConfigView(project: project, accountID: accountID, cache: remoteConfig)
        }
    }

    // MARK: - Apps

    /// The chosen app, always taken from the current project's list (first app by default).
    private func selectedApp(in list: [ProjectApp]) -> ProjectApp? {
        list.first { $0.id == selectedAppID } ?? list.first
    }

    private func appSelection(in list: [ProjectApp]) -> Binding<String?> {
        Binding(get: { selectedApp(in: list)?.id }, set: { selectedAppID = $0 })
    }

    private func loadApps() async {
        guard let accountID else { return }
        let service = FirebaseManagementService(client: services.client(for: accountID))
        let projectID = project.id
        await apps.load(key: AppListKey(accountID: accountID, projectID: projectID)) {
            try await service.listApps(projectID: projectID)
        }
    }

    // MARK: - Recents

    private func recentRows() -> [RecentProject] {
        guard let email = services.accounts.activeAccount?.email else { return [] }
        let projectID = project.id
        let descriptor = FetchDescriptor<RecentProject>(
            predicate: #Predicate { $0.accountEmail == email && $0.projectID == projectID },
            sortBy: [SortDescriptor(\.lastOpened, order: .reverse)])
        do {
            return try context.fetch(descriptor)
        } catch {
            Self.logger.error("Fetching recents failed: \(error)")
            return []
        }
    }

    /// Restores the last section and bumps (or creates) this project's recent entry.
    private func upsertRecent() {
        guard let email = services.accounts.activeAccount?.email else { return }
        if let recent = recentRows().first {
            section = ProjectSection(rawValue: recent.lastSection) ?? .analytics
            recent.lastOpened = .now
            recent.displayName = project.displayName
        } else {
            context.insert(RecentProject(accountEmail: email, projectID: project.id,
                                         displayName: project.displayName, lastSection: section.rawValue))
        }
        save()
    }

    private func saveSection(_ section: ProjectSection) {
        guard let recent = recentRows().first, recent.lastSection != section.rawValue else { return }
        recent.lastSection = section.rawValue
        save()
    }

    private func save() {
        do { try context.save() } catch { Self.logger.error("Saving recents failed: \(error)") }
    }

    private static let logger = Logger(subsystem: "FirebaseAdmin", category: "ProjectDetail")
}

struct AppListKey: Hashable, Sendable {
    let accountID: String
    let projectID: String
}

private struct SectionIdentity: Hashable {
    let accountID: String
    let projectID: String
    let appID: String?
}

#if DEBUG
#Preview("Project detail") {
    NavigationStack {
        ProjectDetailView(project: PreviewData.projects[0])
    }
    .environment(PreviewData.services())
    .modelContainer(PreviewData.container())
}
#endif
