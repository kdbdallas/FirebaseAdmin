import Foundation
import Observation

/// The latest Analytics Data API quota seen for each property this session.
@MainActor @Observable
final class QuotaBoard {
    private(set) var byProperty: [String: (projectName: String, quota: PropertyQuota)] = [:]

    init() {}

    func clear() { byProperty = [:] }

    func update(propertyID: String, projectName: String, quota: PropertyQuota) {
        byProperty[propertyID] = (projectName, quota)
    }
}
