import OSLog
import SwiftData
import SwiftUI

/// A sidebar row. The section is part of the tag so a project listed under Favorites and
/// All projects is still one distinct row in each.
enum SidebarItem: Hashable {
    case favorite(String), recent(String), all(String)

    var projectID: String {
        switch self {
        case let .favorite(id), let .recent(id), let .all(id): id
        }
    }
}

/// Sidebar: account switcher, search, then Favorites, Recent and All projects for the active account.
struct ProjectListView: View {
    @Bindable var model: ProjectListModel
    @Binding var selection: SidebarItem?
    var syncAvailable = true

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var context
    @Query(sort: \FavoriteProject.createdAt) private var favoriteRows: [FavoriteProject]
    @Query(sort: \RecentProject.lastOpened, order: .reverse) private var recentRows: [RecentProject]
    #if DEBUG
    /// `-ShowUsage` (Debug only) opens the Usage sheet at launch, for screenshots.
    @State private var showUsage = ProcessInfo.processInfo.arguments.contains("-ShowUsage")
    #else
    @State private var showUsage = false
    #endif
    @State private var addError: String?

    static let recentLimit = 10

    private var email: String? { services.accounts.activeAccount?.email }

    var body: some View {
        Group {
            if services.accounts.accounts.isEmpty {
                emptyAccountState
            } else {
                projectList
            }
        }
        .navigationTitle("Projects")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                AccountSwitcherMenu()
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showUsage = true
                } label: {
                    Image(systemName: "gauge.with.needle")
                }
                .accessibilityLabel("Usage")
            }
        }
        .safeAreaBar(edge: .bottom) {
            if !syncAvailable {
                Text("iCloud sync unavailable — data stays on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
            }
        }
        .sheet(isPresented: $showUsage) {
            NavigationStack {
                UsageView(diagnosticsProject: selectedProject)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showUsage = false }
                        }
                    }
            }
        }
        .task(id: services.accounts.activeAccountID) { await load() }
    }

    // MARK: - States

    private var emptyAccountState: some View {
        ContentUnavailableView {
            Label("No accounts", systemImage: "person.crop.circle.badge.plus")
        } description: {
            Text("Sign in with Google to see the Firebase projects your account can access.")
        } actions: {
            Button("Add a Google account") {
                Task {
                    do { _ = try await services.accounts.addAccount() } catch AuthError.cancelled {} catch {
                        addError = AccountSwitcherMenu.describe(error)
                    }
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .alert("Couldn't sign in", isPresented: Binding(get: { addError != nil }, set: { if !$0 { addError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(addError ?? "")
        }
    }

    /// False between an account switch and the start of its load: the model still holds the
    /// previous account's list, which must never be shown under the new account.
    private var isCurrent: Bool {
        model.accountID != nil && model.accountID == services.accounts.activeAccountID
    }

    private var projectList: some View {
        let all = isCurrent ? model.visible() : []
        let favoriteIDs = Set(favoriteRows.filter { $0.accountEmail == email }.map(\.projectID))
        let favorites = all.filter { favoriteIDs.contains($0.id) }
        let recents = recentProjects(matching: Set(all.map(\.id)))

        return List(selection: $selection) {
            if !favorites.isEmpty {
                Section("Favorites") {
                    ForEach(favorites) { row($0, tag: .favorite($0.id), isFavorite: true) }
                }
            }
            if !recents.isEmpty {
                Section("Recent") {
                    ForEach(recents) { row($0, tag: .recent($0.id), isFavorite: favoriteIDs.contains($0.id)) }
                }
            }
            if !all.isEmpty {
                Section("All projects (\(all.count))") {
                    ForEach(all) { row($0, tag: .all($0.id), isFavorite: favoriteIDs.contains($0.id)) }
                }
            }
        }
        .overlay { listOverlay(isEmpty: all.isEmpty) }
        .safeAreaInset(edge: .top, spacing: 0) {
            if isCurrent, let error = model.refreshError {
                RefreshErrorBanner(error: error) { Task { await load() } }
                    .background(.bar)
            }
        }
        .searchable(text: $model.searchText, prompt: "Search projects")
        .refreshable { await load() }
    }

    @ViewBuilder private func listOverlay(isEmpty: Bool) -> some View {
        switch isCurrent ? model.projects : .loading {
        case .idle, .loading:
            ProgressView()
        case .failed(let error):
            ErrorStateView(error: error) { Task { await load() } }
                .background(Color(.systemGroupedBackground))
        case .loaded(let projects):
            if projects.isEmpty {
                ContentUnavailableView("No projects", systemImage: "folder",
                                       description: Text("\(email ?? "This account") can't see any Firebase projects."))
            } else if isEmpty {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
    }

    private func row(_ project: FirebaseProject, tag: SidebarItem, isFavorite: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(project.displayName)
                if isFavorite, tag != .favorite(project.id) {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityLabel("Favorite")
                }
            }
            Text(project.id)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .tag(tag)
        .swipeActions(edge: .trailing) {
            favoriteButton(project, isFavorite: isFavorite)
                .tint(.yellow)
        }
        .contextMenu {
            favoriteButton(project, isFavorite: isFavorite)
        }
    }

    private func favoriteButton(_ project: FirebaseProject, isFavorite: Bool) -> some View {
        Button {
            toggleFavorite(project)
        } label: {
            Label(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "star.slash" : "star")
        }
    }

    // MARK: - Data

    /// The 10 most recently opened projects of this account that match the search.
    private func recentProjects(matching visibleIDs: Set<String>) -> [FirebaseProject] {
        var seen = Set<String>()
        let ids = recentRows
            .filter { $0.accountEmail == email && seen.insert($0.projectID).inserted }
            .map(\.projectID)
        return ids.compactMap(model.project(id:))
            .prefix(Self.recentLimit)
            .filter { visibleIDs.contains($0.id) }
    }

    private func toggleFavorite(_ project: FirebaseProject) {
        guard let email else { return }
        let matches = favoriteRows.filter { $0.accountEmail == email && $0.projectID == project.id }
        if matches.isEmpty {
            context.insert(FavoriteProject(accountEmail: email, projectID: project.id, displayName: project.displayName))
        } else {
            matches.forEach(context.delete)
        }
        do { try context.save() } catch { Self.logger.error("Saving favorites failed: \(error)") }
    }

    /// The project selected in the sidebar, if it is in the loaded list (Diagnostics needs one).
    private var selectedProject: FirebaseProject? {
        guard let id = selection?.projectID, isCurrent else { return nil }
        guard case let .loaded(all) = model.projects else { return nil }
        return all.first { $0.id == id }
    }

    private func load() async {
        await model.load(services: services)
    }

    private static let logger = Logger(subsystem: "FirebaseAdmin", category: "ProjectList")
}

#if DEBUG
#Preview("Project list") {
    @Previewable @State var model = ProjectListModel()
    @Previewable @State var selection: SidebarItem?
    NavigationStack {
        ProjectListView(model: model, selection: $selection, syncAvailable: false)
    }
    .environment(PreviewData.services())
    .modelContainer(PreviewData.container())
}

#Preview("No accounts") {
    @Previewable @State var model = ProjectListModel()
    @Previewable @State var selection: SidebarItem?
    NavigationStack {
        ProjectListView(model: model, selection: $selection)
    }
    .environment(PreviewData.services(signedIn: false))
    .modelContainer(PreviewData.container())
}
#endif
