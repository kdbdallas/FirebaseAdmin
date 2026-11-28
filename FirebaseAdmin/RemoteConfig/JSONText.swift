import Foundation

/// Lays out JSON text for reading. Only whitespace between tokens ever changes: key order, number
/// spelling and string escapes stay exactly as written.
enum JSONText {
    /// One line of a change between two JSON values.
    enum DiffLine: Equatable, Sendable {
        case same(String), removed(String), added(String)
        /// Unchanged lines left out.
        case gap
    }

    /// Why the text isn't valid JSON, pointing at the spot where possible; nil when it is valid.
    /// Stricter than `JSONSerialization`, which lets a comma trail the last item.
    static func problem(in text: String) -> String? {
        let punctuation = Set(" \t\r\n{}[]:,\"".unicodeScalars)
        let literals = Set("0123456789-+.eEtruefalsn".unicodeScalars)
        var line = 1
        var inString = false
        var escaped = false
        var commaLine: Int? // set while a comma is the last thing outside whitespace
        for scalar in text.unicodeScalars {
            if scalar == "\n" { line += 1 }
            if inString {
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" { inString = false }
                continue
            }
            guard punctuation.contains(scalar) || literals.contains(scalar) else {
                let code = String(format: "U+%04X", scalar.value)
                let invisible = scalar.properties.isWhitespace || scalar.properties.generalCategory == .format
                    || scalar.properties.generalCategory == .control
                let name = invisible ? "an invisible character (\(code))" : "\(scalar) (\(code))"
                return "Line \(line): \(name) isn't allowed outside quotes."
            }
            switch scalar {
            case " ", "\t", "\r", "\n": continue
            case ",": commaLine = line
            case "}", "]":
                if let commaLine { return "Line \(commaLine): extra comma before \(scalar)." }
            default:
                commaLine = nil
                if scalar == "\"" { inString = true }
            }
        }
        do {
            _ = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            return nil
        } catch {
            return (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
        }
    }

    /// Indented, one key or element per line; nil when the text isn't valid JSON.
    static func pretty(_ text: String) -> String? { reformat(text, indented: true) }

    /// Everything on one line without spacing; nil when the text isn't valid JSON.
    static func compact(_ text: String) -> String? { reformat(text, indented: false) }

    /// Whether the text is a JSON object or array.
    static func isContainer(_ text: String) -> Bool {
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first
        return (first == "{" || first == "[") && RemoteConfigValueType.json.accepts(text)
    }

    /// What to show for a stored value: single-line JSON is indented, text someone already laid
    /// out over several lines (or that isn't JSON) is shown as it is.
    static func display(_ text: String) -> String {
        isMultiline(text) ? text : pretty(text) ?? text
    }

    /// What to store for typed text that replaces `base`. A change of spacing alone is no change,
    /// and a value that was on one line stays on one line.
    static func staging(_ typed: String, base: String?) -> String {
        guard let packed = compact(typed) else { return typed }
        if let base, compact(base) == packed { return base }
        if let base, isMultiline(base) { return typed }
        return packed
    }

    /// The indented old and new text when a change is worth showing line by line: each side is a
    /// JSON object or array, or one side is and the other has no explicit value.
    static func diffPair(old: RemoteConfigValue?, new: RemoteConfigValue?) -> (old: String?, new: String?)? {
        let sides = [old, new].map { value -> String? in
            if case .value(let text) = value { text } else { nil }
        }
        guard sides.contains(where: { $0 != nil }),
              sides.allSatisfy({ $0.map(isContainer) ?? true }) else { return nil }
        return (sides[0], sides[1])
    }

    /// Line differences between the indented forms, keeping `context` unchanged lines around each.
    static func diff(old: String?, new: String?, context: Int = 2) -> [DiffLine] {
        let before = lines(old), after = lines(new)
        var removed = Set<Int>(), added = Set<Int>()
        for change in after.difference(from: before) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var all: [DiffLine] = []
        var i = 0, j = 0
        while i < before.count || j < after.count {
            if removed.contains(i) {
                all.append(.removed(before[i])); i += 1
            } else if added.contains(j) {
                all.append(.added(after[j])); j += 1
            } else {
                all.append(.same(before[i])); i += 1; j += 1
            }
        }
        let changed = all.indices.filter { if case .same = all[$0] { false } else { true } }
        var result: [DiffLine] = []
        for index in all.indices {
            if changed.contains(where: { abs($0 - index) <= context }) {
                result.append(all[index])
            } else if result.last != .gap {
                result.append(.gap)
            }
        }
        return result
    }

    private static func lines(_ text: String?) -> [String] {
        guard let text else { return [] }
        return (pretty(text) ?? text).components(separatedBy: "\n")
    }

    private static func isMultiline(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.contains { $0 == "\n" || $0 == "\r" }
    }

    private static func reformat(_ text: String, indented: Bool) -> String? {
        guard RemoteConfigValueType.json.accepts(text) else { return nil }
        let scalars = Array(text.unicodeScalars)
        let spacing: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r"]
        var out = String.UnicodeScalarView()
        var depth = 0
        var inString = false
        var escaped = false
        var index = 0

        func newline() {
            guard indented else { return }
            out.append("\n")
            out.append(contentsOf: String(repeating: "  ", count: max(depth, 0)).unicodeScalars)
        }

        while index < scalars.count {
            let scalar = scalars[index]
            index += 1
            if inString {
                out.append(scalar)
                if escaped { escaped = false }
                else if scalar == "\\" { escaped = true }
                else if scalar == "\"" { inString = false }
                continue
            }
            switch scalar {
            case "\"":
                inString = true
                out.append(scalar)
            case "{", "[":
                out.append(scalar)
                let close: Unicode.Scalar = scalar == "{" ? "}" : "]"
                while index < scalars.count, spacing.contains(scalars[index]) { index += 1 }
                if index < scalars.count, scalars[index] == close {
                    out.append(close) // empty containers stay together
                    index += 1
                } else {
                    depth += 1
                    newline()
                }
            case "}", "]":
                depth -= 1
                newline()
                out.append(scalar)
            case ",":
                out.append(scalar)
                newline()
            case ":":
                out.append(scalar)
                if indented { out.append(" ") }
            default:
                if !spacing.contains(scalar) { out.append(scalar) }
            }
        }
        return String(out)
    }
}
