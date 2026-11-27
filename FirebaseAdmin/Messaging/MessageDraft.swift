import Foundation

enum MessageTarget: Equatable, Sendable {
    case topic(String), token(String), condition(String)

    var kind: String {
        switch self {
        case .topic: "topic"
        case .token: "token"
        case .condition: "condition"
        }
    }

    /// The value as sent to FCM. A topic never carries the `/topics/` prefix.
    var value: String {
        switch self {
        case .topic(let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("/topics/") ? String(trimmed.dropFirst("/topics/".count)) : trimmed
        case .token(let s), .condition(let s):
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Topics and conditions can reach many people at once.
    var isBroadcast: Bool {
        switch self {
        case .topic, .condition: true
        case .token: false
        }
    }
}

struct DataPair: Identifiable, Equatable, Sendable {
    let id = UUID()
    var key = ""
    var value = ""
}

enum DraftProblem: Equatable {
    case emptyTarget, invalidTopicName, emptyContent, invalidImageURL
    case duplicateDataKey(String)
    case reservedDataKey(String)

    var message: String {
        switch self {
        case .emptyTarget: "Enter who to send to."
        case .invalidTopicName: "Topic names may only use letters, numbers and - _ . ~ %."
        case .emptyContent: "Add a title, a body or data."
        case .invalidImageURL: "The image URL must start with https://."
        case .duplicateDataKey(let k): "Data key \"\(k)\" is used more than once."
        case .reservedDataKey(let k): "Data key \"\(k)\" is reserved by FCM."
        }
    }
}

struct MessageDraft: Equatable, Sendable {
    var target: MessageTarget
    var title = ""
    var body = ""
    var imageURL = ""
    var data: [DataPair] = []
    var iosSound = true
    var iosBadge: Int? = nil
    var iosContentAvailable = false
    var androidHighPriority = true
    var androidChannelID = ""

    private static let reservedKeys: Set<String> = ["from", "notification", "message_type"]
    private static let reservedPrefixes = ["google.", "gcm."]

    /// Rows with an empty key are ignored: they are neither validated nor sent.
    private var activeData: [DataPair] { data.filter { !$0.key.isEmpty } }

    func problems() -> [DraftProblem] {
        var result: [DraftProblem] = []
        let value = target.value
        if value.isEmpty {
            result.append(.emptyTarget)
        } else if case .topic = target,
                  value.range(of: "^[a-zA-Z0-9\\-_.~%]{1,900}$", options: .regularExpression) == nil {
            result.append(.invalidTopicName)
        }
        if title.isEmpty && body.isEmpty && activeData.isEmpty { result.append(.emptyContent) }
        let image = imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !image.isEmpty {
            let url = URL(string: image)
            if url?.scheme?.lowercased() != "https" || url?.host()?.isEmpty != false { result.append(.invalidImageURL) }
        }
        var seen = Set<String>()
        var reportedDuplicates = Set<String>()
        for pair in activeData {
            if Self.reservedKeys.contains(pair.key) || Self.reservedPrefixes.contains(where: pair.key.hasPrefix) {
                result.append(.reservedDataKey(pair.key))
            }
            if !seen.insert(pair.key).inserted, reportedDuplicates.insert(pair.key).inserted {
                result.append(.duplicateDataKey(pair.key))
            }
        }
        return result
    }

    /// FCM v1 `messages:send` body. Only non-empty parts are included.
    func requestBody(validateOnly: Bool) throws -> Data {
        var message: [String: Any] = [target.kind: target.value]

        var notification: [String: Any] = [:]
        if !title.isEmpty { notification["title"] = title }
        if !body.isEmpty { notification["body"] = body }
        let image = imageURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !image.isEmpty { notification["image"] = image }
        if !notification.isEmpty { message["notification"] = notification }

        if !activeData.isEmpty {
            message["data"] = Dictionary(activeData.map { ($0.key, $0.value) }) { _, last in last }
        }

        var aps: [String: Any] = [:]
        if iosSound { aps["sound"] = "default" }
        if let iosBadge { aps["badge"] = iosBadge }
        if iosContentAvailable { aps["content-available"] = 1 }
        if !aps.isEmpty { message["apns"] = ["payload": ["aps": aps]] }

        var android: [String: Any] = [:]
        if androidHighPriority { android["priority"] = "HIGH" }
        let channel = androidChannelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !channel.isEmpty { android["notification"] = ["channel_id": channel] }
        if !android.isEmpty { message["android"] = android }

        var root: [String: Any] = ["message": message]
        if validateOnly { root["validate_only"] = true }
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }
}
