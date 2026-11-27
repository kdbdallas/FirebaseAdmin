import Foundation

/// This month's BigQuery usage per ledger key, for the Usage screen.
struct UsageSummary: Equatable {
    struct Row: Equatable, Identifiable {
        /// The ledger key.
        let id: String
        let label: String
        let bytes: Int64
        /// `bytes` over the free tier; above 1 means past it.
        let fractionOfFree: Double
        /// Only the portion over the free tier; always 0 for a sandbox project.
        let estimatedCostUSD: Decimal
        let isSandbox: Bool
    }

    /// Sorted by bytes, largest first.
    let rows: [Row]

    /// The fullest row at or above the policy's warning share of the free tier, if any.
    let warning: Row?

    /// Banner text for `warning`, worded like the Performance tab's banner.
    func warningMessage(policy: CostPolicy) -> String? {
        warning.map { "\($0.label): \(CostCopy.banner(fraction: $0.fractionOfFree, policy: policy))" }
    }

    static func make(entries: [UsageEntry], monthKey: String, policy: CostPolicy) -> UsageSummary {
        var totals: [String: Int64] = [:]
        for entry in entries where entry.monthKey == monthKey {
            let (sum, overflow) = totals[entry.ledgerKey, default: 0].addingReportingOverflow(entry.bytesBilled)
            totals[entry.ledgerKey] = overflow ? .max : sum
        }
        let rows = totals.map { key, bytes in
            let isSandbox = key.hasPrefix(sandboxPrefix)
            let over = max(bytes - policy.freeTierBytes, 0)
            return Row(id: key, label: label(for: key), bytes: bytes,
                       fractionOfFree: policy.freeTierBytes > 0 ? Double(bytes) / Double(policy.freeTierBytes) : .infinity,
                       // An unreadable billing status is treated as billed, the conservative choice.
                       estimatedCostUSD: isSandbox ? 0 : CostGuard.costUSD(bytes: over, pricePerTiB: policy.pricePerTiB),
                       isSandbox: isSandbox)
        }
        let sorted = rows.sorted { ($0.bytes, $1.id) > ($1.bytes, $0.id) }
        return UsageSummary(rows: sorted, warning: sorted.first { $0.fractionOfFree >= policy.warnFraction })
    }

    private static let sandboxPrefix = "sandbox:"
    private static let unknownPrefix = "unknown:"
    private static let accountPrefix = "billingAccounts/"

    static func label(for key: String) -> String {
        if key.hasPrefix(sandboxPrefix) { return "\(key.dropFirst(sandboxPrefix.count)) (sandbox)" }
        if key.hasPrefix(unknownPrefix) { return "\(key.dropFirst(unknownPrefix.count)) (billing unknown)" }
        if key.hasPrefix(accountPrefix) { return "Billing account \(key.dropFirst(accountPrefix.count).prefix(6))…" }
        return key
    }
}
