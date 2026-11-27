import Foundation
import Observation

/// State of the Analytics section: the project's GA4 link and the overview for the chosen
/// property, date range and stream.
@MainActor @Observable
final class AnalyticsLoader {
    /// `nil` once loaded means Analytics isn't linked for the project.
    let link = LoadCoordinator<AppListKey, AnalyticsLink?>()
    let overview = LoadCoordinator<AnalyticsKey, AnalyticsOverview>()

    func loadLink(client: GoogleAPIClient, key: AppListKey) async {
        let service = FirebaseManagementService(client: client)
        await link.load(key: key) { try await service.analyticsLink(projectID: key.projectID) }
    }

    /// Publishes the loaded quota to `quotaBoard` (under `projectName`) for the Usage screen.
    func loadOverview(client: GoogleAPIClient, key: AnalyticsKey, projectID: String,
                      projectName: String? = nil, quotaBoard: QuotaBoard? = nil) async {
        let service = AnalyticsService(client: client)
        await overview.load(key: key) {
            try await service.overview(propertyID: key.propertyID, range: key.range,
                                       streamID: key.streamID, projectID: projectID)
        }
        if let quotaBoard, overview.key == key, case let .loaded(loaded) = overview.state, let quota = loaded.quota {
            quotaBoard.update(propertyID: key.propertyID, projectName: projectName ?? projectID, quota: quota)
        }
    }
}
