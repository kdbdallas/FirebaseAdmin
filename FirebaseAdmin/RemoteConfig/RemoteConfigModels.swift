import Foundation

enum RemoteConfigValueType: String, Sendable {
    case string = "STRING", boolean = "BOOLEAN", number = "NUMBER", json = "JSON"

    init(wire: String?) {
        self = wire.flatMap(RemoteConfigValueType.init(rawValue:)) ?? .string
    }

    func accepts(_ text: String) -> Bool {
        switch self {
        case .string: return true
        case .boolean: return text == "true" || text == "false"
        case .number:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Double() also accepts "nan", "inf" and hex floats, which the SDK cannot parse.
            guard !trimmed.localizedCaseInsensitiveContains("x"), let d = Double(trimmed) else { return false }
            return d.isFinite
        case .json:
            guard let data = text.data(using: .utf8) else { return false }
            return (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil
        }
    }
}

enum RemoteConfigManager: Sendable, Equatable {
    case rollout, personalization, experiment

    var label: String {
        switch self {
        case .rollout: "Managed by a rollout"
        case .personalization: "Managed by Personalization"
        case .experiment: "Managed by an A/B test"
        }
    }
}

enum RemoteConfigValue: Sendable, Equatable {
    case value(String)
    case inAppDefault
    case managed(RemoteConfigManager)

    var isEditable: Bool {
        if case .managed = self { return false }
        return true
    }

    /// Nil for a shape we don't recognise, so it is treated as absent (and never written).
    init?(json: JSONValue) {
        guard case .object(let o) = json else { return nil }
        if o["experimentValue"] != nil { self = .managed(.experiment) }
        else if o["rolloutValue"] != nil { self = .managed(.rollout) }
        else if o["personalizationValue"] != nil { self = .managed(.personalization) }
        // Any sibling key we don't know would be dropped by an edit, so such a value isn't editable.
        else if o.count != 1 { return nil }
        else if case .bool(true)? = o["useInAppDefault"] { self = .inAppDefault }
        else if case .string(let s)? = o["value"] { self = .value(s) }
        else { return nil }
    }

    var json: JSONValue? {
        switch self {
        case .value(let s): .object(["value": .string(s)])
        case .inAppDefault: .object(["useInAppDefault": .bool(true)])
        case .managed: nil
        }
    }
}

/// One editable cell: a parameter's default (`condition == nil`) or one of its conditional values.
struct RemoteConfigSlot: Hashable, Sendable {
    let parameterKey: String
    let condition: String?
}

struct RemoteConfigCondition: Sendable, Equatable {
    let name: String
    let tagColor: String?
}

struct RemoteConfigConditionalValue: Sendable, Equatable {
    let condition: String
    let value: RemoteConfigValue
}

struct RemoteConfigParameter: Identifiable, Sendable, Equatable {
    var id: String { key }
    let key: String
    let group: String?
    let description: String?
    let valueType: RemoteConfigValueType
    let defaultValue: RemoteConfigValue?
    let conditionalValues: [RemoteConfigConditionalValue]
}

struct RemoteConfigVersion: Sendable, Equatable {
    let number: String?
    let updateTime: Date?
    let updateUserEmail: String?
}

struct RemoteConfigTemplate: Sendable, Equatable {
    /// The full document as received; the source of truth for everything we write back.
    let raw: JSONValue
    let etag: String?
    let parameters: [RemoteConfigParameter]
    let conditions: [RemoteConfigCondition]
    let version: RemoteConfigVersion?

    static let empty = RemoteConfigTemplate(emptyRaw: ())

    private init(emptyRaw: Void) {
        raw = .object([:])
        etag = nil
        parameters = []
        conditions = []
        version = nil
    }

    init(raw: JSONValue, etag: String?) throws {
        guard case .object(let root) = raw else {
            throw GoogleAPIError.decoding("Remote Config template is not a JSON object")
        }
        self.raw = raw
        self.etag = etag

        let conditions: [RemoteConfigCondition] = (root["conditions"]?.arrayValue ?? []).compactMap {
            guard let name = $0["name"]?.stringValue else { return nil }
            return RemoteConfigCondition(name: name, tagColor: $0["tagColor"]?.stringValue)
        }
        self.conditions = conditions
        let order = Dictionary(conditions.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })

        func parameter(key: String, json: JSONValue, group: String?) -> RemoteConfigParameter {
            let conditional = (json["conditionalValues"]?.objectValue ?? [:]).compactMap { name, value in
                RemoteConfigValue(json: value).map { RemoteConfigConditionalValue(condition: name, value: $0) }
            }.sorted {
                switch (order[$0.condition], order[$1.condition]) {
                case let (a?, b?): a < b
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): $0.condition < $1.condition
                }
            }
            return RemoteConfigParameter(
                key: key, group: group,
                description: json["description"]?.stringValue,
                valueType: RemoteConfigValueType(wire: json["valueType"]?.stringValue),
                defaultValue: json["defaultValue"].flatMap(RemoteConfigValue.init(json:)),
                conditionalValues: conditional)
        }

        var grouped: [RemoteConfigParameter] = []
        let groups = root["parameterGroups"]?.objectValue ?? [:]
        for groupName in groups.keys.sorted() {
            let params = groups[groupName]?["parameters"]?.objectValue ?? [:]
            grouped += params.keys.sorted().map { parameter(key: $0, json: params[$0]!, group: groupName) }
        }
        let top = root["parameters"]?.objectValue ?? [:]
        parameters = grouped + top.keys.sorted().map { parameter(key: $0, json: top[$0]!, group: nil) }

        if let v = root["version"], v.objectValue != nil {
            version = RemoteConfigVersion(
                number: v["versionNumber"]?.stringValue,
                updateTime: v["updateTime"]?.stringValue.flatMap(Self.parseDate),
                updateUserEmail: v["updateUser"]?["email"]?.stringValue)
        } else {
            version = nil
        }
    }

    private static func parseDate(_ s: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: s) ?? ISO8601DateFormatter().date(from: s)
    }

    func value(at slot: RemoteConfigSlot) -> RemoteConfigValue? {
        guard let p = parameters.first(where: { $0.key == slot.parameterKey }) else { return nil }
        guard let condition = slot.condition else { return p.defaultValue }
        return p.conditionalValues.first { $0.condition == condition }?.value
    }

    /// The raw tree with only the given slots replaced. Managed or missing slots are skipped.
    func applying(_ changes: [RemoteConfigSlot: RemoteConfigValue]) -> JSONValue {
        var result = raw
        for (slot, newValue) in changes {
            guard let json = newValue.json,
                  value(at: slot)?.isEditable == true,
                  let p = parameters.first(where: { $0.key == slot.parameterKey }) else { continue }
            var path = p.group.map { ["parameterGroups", $0, "parameters"] } ?? ["parameters"]
            path.append(p.key)
            path += slot.condition.map { ["conditionalValues", $0] } ?? ["defaultValue"]
            result = result.setting(path, to: json)
        }
        return result
    }
}
