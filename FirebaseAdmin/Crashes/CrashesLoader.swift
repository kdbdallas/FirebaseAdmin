import Foundation
import Observation

struct CrashesKey: Hashable, Sendable {
    let accountID: String
    let projectID: String
    let appID: String
    let range: DateRangeOption
}

struct IssueDetailKey: Hashable, Sendable {
    let key: CrashesKey
    let issueID: String
}

/// State of the Crashes section for one account, project, app and range.
@MainActor @Observable
final class CrashesLoader {
    let summary = LoadCoordinator<CrashesKey, CrashSummary>()

    func load(client: GoogleAPIClient, key: CrashesKey, projectNumber: String, app: ProjectApp) async {
        let service = CrashlyticsService(client: client)
        await summary.load(key: key) {
            try await service.summary(projectNumber: projectNumber, app: app, range: key.range)
        }
    }
}

/// The latest event and version breakdown for one issue; a missing event is not an error.
@MainActor @Observable
final class IssueDetailLoader {
    let detail = LoadCoordinator<IssueDetailKey, IssueDetail>()

    func load(client: GoogleAPIClient, key: IssueDetailKey, projectNumber: String, appID: String, sampleEvent: String?) async {
        let service = CrashlyticsService(client: client)
        await detail.load(key: key) {
            async let versions = try? service.issueVersions(projectNumber: projectNumber, appID: appID,
                                                            issueID: key.issueID, range: key.key.range)
            let event = try await service.latestEvent(projectNumber: projectNumber, appID: appID, issueID: key.issueID,
                                                      sampleEvent: sampleEvent, range: key.key.range)
            // Best-effort: a failed breakdown leaves the rest of the detail intact.
            return await IssueDetail(event: event, versions: versions ?? [])
        }
    }
}
