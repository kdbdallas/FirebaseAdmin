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

/// The latest event for one issue (the stack trace); a missing event is not an error.
@MainActor @Observable
final class IssueDetailLoader {
    let event = LoadCoordinator<IssueDetailKey, CrashEvent?>()

    func load(client: GoogleAPIClient, key: IssueDetailKey, projectNumber: String, appID: String, sampleEvent: String?) async {
        let service = CrashlyticsService(client: client)
        await event.load(key: key) {
            try await service.latestEvent(projectNumber: projectNumber, appID: appID, issueID: key.issueID,
                                          sampleEvent: sampleEvent, range: key.key.range)
        }
    }
}
