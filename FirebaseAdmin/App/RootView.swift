import SwiftUI

/// Temporary spike screen: replaced when the real navigation lands.
struct RootView: View {
    @Environment(AppServices.self) private var services
    @State private var projects: [FirebaseProject] = []
    @State private var search = ""
    @State private var errorMessage: String?
    @State private var isLoadingProjects = false

    var body: some View {
        NavigationStack {
            if let message = services.configurationError {
                ContentUnavailableView("Not configured", systemImage: "key.slash", description: Text(message))
            } else {
                content
            }
        }
    }

    private var content: some View {
        List {
            Section("Accounts") {
                ForEach(services.accounts.accounts) { account in
                    Button {
                        services.accounts.setActive(account.id)
                    } label: {
                        HStack {
                            Text(account.email)
                            Spacer()
                            if account.id == services.accounts.activeAccountID { Image(systemName: "checkmark") }
                        }
                    }
                }
                Button("Add account") {
                    Task {
                        do { _ = try await services.accounts.addAccount() } catch AuthError.cancelled {} catch {
                            errorMessage = String(describing: error)
                        }
                    }
                }
            }
            if let errorMessage {
                Section { Text(errorMessage).foregroundStyle(.red) }
            }
            if services.accounts.activeAccountID != nil {
                Section("Projects") {
                    if isLoadingProjects { ProgressView() }
                    ForEach(ProjectSearch.filter(projects, query: search)) { project in
                        NavigationLink(project.displayName) { DiagnosticsView(project: project) }
                    }
                }
            }
        }
        .navigationTitle("Firebase Admin")
        .searchable(text: $search)
        .task(id: services.accounts.activeAccountID) { await loadProjects() }
    }

    private func loadProjects() async {
        projects = []
        guard let management = services.management else { return }
        isLoadingProjects = true
        defer { isLoadingProjects = false }
        do {
            projects = try await management.listProjects()
            errorMessage = nil
        } catch is CancellationError {
        } catch {
            errorMessage = DiagnosticsRunner.describe(error)
        }
    }
}
