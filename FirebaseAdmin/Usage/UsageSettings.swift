import Foundation

/// The user-editable parts of `CostPolicy`, stored in `UserDefaults` (the Usage screen edits them).
/// Both values are stored as plain numbers so `@AppStorage` (Double / Int) can bind to them.
struct UsageSettings {
    static let pricePerTiBKey = "pricePerTiB"
    static let maxBytesBilledPerQueryKey = "maxBytesBilledPerQuery"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Falls back to the default for a missing, negative or unreadable value.
    var pricePerTiB: Decimal {
        get {
            let stored = defaults.object(forKey: Self.pricePerTiBKey)
            let text: String? = switch stored {
            case let number as NSNumber: String(number.doubleValue)
            case let string as String: string
            default: nil
            }
            guard let text, let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                  value >= 0, !value.isNaN else { return CostPolicy().pricePerTiB }
            return value
        }
        nonmutating set {
            // Going through the decimal string keeps 6.25 exact when read back.
            defaults.set(Double(newValue.description) ?? 0, forKey: Self.pricePerTiBKey)
        }
    }

    /// Falls back to the default for a missing or non-positive value.
    var maxBytesBilledPerQuery: Int64 {
        get {
            guard let number = defaults.object(forKey: Self.maxBytesBilledPerQueryKey) as? NSNumber,
                  number.int64Value > 0 else { return CostPolicy().maxBytesBilledPerQuery }
            return number.int64Value
        }
        nonmutating set {
            defaults.set(Int(newValue), forKey: Self.maxBytesBilledPerQueryKey)
        }
    }

    var policy: CostPolicy {
        CostPolicy(pricePerTiB: pricePerTiB, maxBytesBilledPerQuery: maxBytesBilledPerQuery)
    }
}
