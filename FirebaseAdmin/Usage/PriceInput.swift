import Foundation

/// Validation for the price-per-TiB text field.
enum PriceInput {
    /// A plain non-negative number: digits with at most one `.` or `,` separator. No sign,
    /// grouping separators or trailing text. `nil` for anything else.
    static func parse(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard trimmed.wholeMatch(of: /[0-9]+([.,][0-9]+)?/) != nil else { return nil }
        return Decimal(string: trimmed.replacingOccurrences(of: ",", with: "."), locale: Locale(identifier: "en_US_POSIX"))
    }
}
