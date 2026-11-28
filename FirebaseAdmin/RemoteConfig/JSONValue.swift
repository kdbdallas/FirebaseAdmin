import Foundation

/// A lossless JSON tree. Remote Config templates are edited as a whole document, so anything we
/// don't model (experiments, rollouts, future fields) must survive a decode/encode round trip.
enum JSONValue: Sendable, Equatable, Codable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case integer(Int64)
    case double(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .integer(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .integer(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }

    static func parse(_ data: Data) throws -> JSONValue {
        do { return try JSONDecoder.google.decode(JSONValue.self, from: data) }
        catch { throw GoogleAPIError.decoding(error.localizedDescription) }
    }

    func encoded() throws -> Data { try JSONEncoder.google.encode(self) }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    func value(at path: [String]) -> JSONValue? {
        guard let head = path.first else { return self }
        return self[head]?.value(at: Array(path.dropFirst()))
    }

    /// Returns a copy with `newValue` at `path`, creating intermediate objects as needed.
    func setting(_ path: [String], to newValue: JSONValue) -> JSONValue {
        guard let head = path.first else { return newValue }
        var object = objectValue ?? [:]
        object[head] = (object[head] ?? .object([:])).setting(Array(path.dropFirst()), to: newValue)
        return .object(object)
    }
}
