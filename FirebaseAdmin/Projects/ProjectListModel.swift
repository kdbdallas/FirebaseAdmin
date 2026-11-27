import Foundation
import Observation

/// The active account's projects, loaded once per account and filtered locally by search text.
@MainActor @Observable
final class ProjectListModel {
    var searchText = ""

    @ObservationIgnored private let coordinator = LoadCoordinator<String, [FirebaseProject]>()

    /// Mirrors the coordinator, so a switch to another account shows `.loading`, never the old list.
    var projects: LoadState<[FirebaseProject]> { coordinator.state }

    /// The account whose projects `projects` belongs to (or is loading).
    var accountID: String? { coordinator.key }

    init() {}

    func load(using service: FirebaseManagementService, accountID: String) async {
        await coordinator.load(key: accountID) { try await service.listProjects() }
    }

    func reset() {
        coordinator.reset()
    }

    /// Projects matching `searchText`, sorted by display name.
    func visible() -> [FirebaseProject] {
        ProjectSearch.filter(projects.value ?? [], query: searchText)
    }

    /// Looks a project up in the loaded list (used to resolve favorites, recents and selection).
    func project(id: String) -> FirebaseProject? {
        projects.value?.first { $0.id == id }
    }
}
