import OSLog
import SwiftData
import SwiftUI

/// App shell: the project sidebar and the selected project's detail, or the configuration
/// message when the Google client ID is missing.
struct RootView: View {
    var syncAvailable = true

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = ProjectListModel()
    @State private var selection: SidebarItem?

    var body: some View {
        Group {
            if let message = services.configurationError {
                NavigationStack {
                    ContentUnavailableView("Not configured", systemImage: "key.slash", description: Text(message))
                }
            } else {
                shell
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            // Picks up accounts that arrived (or left) through iCloud Keychain, and merges
            // duplicates that CloudKit sync brought in.
            services.accounts.reloadFromStore()
            do { try Deduplicator.run(in: context) } catch {
                Logger(subsystem: "FirebaseAdmin", category: "Persistence").error("Deduplication failed: \(error)")
            }
        }
    }

    private var shell: some View {
        NavigationSplitView {
            ProjectListView(model: model, selection: $selection, syncAvailable: syncAvailable)
        } detail: {
            NavigationStack {
                detail
            }
        }
        .onChange(of: services.accounts.activeAccountID) { selection = nil }
    }

    @ViewBuilder private var detail: some View {
        if let selection, let accountID = services.accounts.activeAccountID {
            // Resolve only against the active account's list, so a selection can never show a
            // project from the previous account.
            if model.accountID == accountID, let project = model.project(id: selection.projectID) {
                ProjectDetailView(project: project)
                    .id(DetailIdentity(accountID: accountID, projectID: project.id))
            } else if model.accountID == accountID, let error = model.projects.error {
                ErrorStateView(error: error) { Task { await model.load(services: services) } }
            } else if model.accountID == accountID, model.projects.value != nil {
                ContentUnavailableView("Project unavailable", systemImage: "questionmark.folder",
                                       description: Text("This project isn't in the account's project list."))
            } else {
                ProgressView()
            }
        } else {
            ContentUnavailableView("Select a project", systemImage: "sidebar.left",
                                   description: Text("Choose a Firebase project from the list."))
        }
    }
}

private struct DetailIdentity: Hashable {
    let accountID: String
    let projectID: String
}
