import Foundation
import SwiftData

// CloudKit rules: no unique attributes, every property defaulted or optional.

@Model final class FavoriteProject {
    var accountEmail: String = ""
    var projectID: String = ""
    var displayName: String = ""
    var createdAt: Date = Date.now

    init(accountEmail: String = "", projectID: String = "", displayName: String = "", createdAt: Date = .now) {
        self.accountEmail = accountEmail
        self.projectID = projectID
        self.displayName = displayName
        self.createdAt = createdAt
    }
}

@Model final class RecentProject {
    var accountEmail: String = ""
    var projectID: String = ""
    var displayName: String = ""
    var lastOpened: Date = Date.now
    var lastSection: String = "analytics"

    init(accountEmail: String = "", projectID: String = "", displayName: String = "",
         lastOpened: Date = .now, lastSection: String = "analytics") {
        self.accountEmail = accountEmail
        self.projectID = projectID
        self.displayName = displayName
        self.lastOpened = lastOpened
        self.lastSection = lastSection
    }
}

@Model final class SavedTopic {
    var projectID: String = ""
    var name: String = ""
    var createdAt: Date = Date.now

    init(projectID: String = "", name: String = "", createdAt: Date = .now) {
        self.projectID = projectID
        self.name = name
        self.createdAt = createdAt
    }
}

@Model final class SentMessage {
    var projectID: String = ""
    var sentAt: Date = Date.now
    var targetKind: String = ""
    var targetValue: String = ""
    var title: String = ""
    var body: String = ""
    var messageName: String?
    var errorText: String?
    var validateOnly: Bool = false

    init(projectID: String = "", sentAt: Date = .now, targetKind: String = "", targetValue: String = "",
         title: String = "", body: String = "", messageName: String? = nil,
         errorText: String? = nil, validateOnly: Bool = false) {
        self.projectID = projectID
        self.sentAt = sentAt
        self.targetKind = targetKind
        self.targetValue = targetValue
        self.title = title
        self.body = body
        self.messageName = messageName
        self.errorText = errorText
        self.validateOnly = validateOnly
    }
}

@Model final class UsageEntry {
    var ledgerKey: String = ""
    var monthKey: String = ""
    var bytesBilled: Int64 = 0
    var projectID: String = ""
    var date: Date = Date.now

    init(ledgerKey: String = "", monthKey: String = "", bytesBilled: Int64 = 0,
         projectID: String = "", date: Date = .now) {
        self.ledgerKey = ledgerKey
        self.monthKey = monthKey
        self.bytesBilled = bytesBilled
        self.projectID = projectID
        self.date = date
    }
}
