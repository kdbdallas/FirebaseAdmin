import Foundation

/// What to do before running a screen's BigQuery queries.
enum CostDecision: Equatable, Sendable {
    case proceed
    /// Usage after the queries would be at or above the warning share of the free tier.
    case proceedWithWarning(usedFractionAfter: Double)
    /// A billed (or possibly billed) account would go past the free tier; `estimatedCostUSD` covers
    /// only the bytes beyond it.
    case needsConfirmation(estimatedCostUSD: Decimal, usedFractionAfter: Double)
    /// One query's size check is over the per-query `maximumBytesBilled`; BigQuery would reject it.
    case blockedOverPerQueryLimit(estimatedBytes: Int64, limit: Int64)
    /// A sandbox project would go past its free 1 TiB; BigQuery would fail the queries (never bill).
    case sandboxLimitReached

    /// Share of the free tier used after the queries, when the decision carries it.
    var usedFractionAfter: Double? {
        switch self {
        case let .proceedWithWarning(fraction), let .needsConfirmation(_, fraction): fraction
        default: nil
        }
    }
}

/// Pure cost rules for the app's own BigQuery usage.
enum CostGuard {
    static let mebibyte: Int64 = 1_048_576
    static let minimumBilledBytes: Int64 = 10 * mebibyte
    static let tebibyte: Int64 = 1_099_511_627_776

    /// BigQuery on-demand billing: at least 10 MiB per query, rounded up to a whole MiB.
    static func billableBytes(_ processed: Int64) -> Int64 {
        let bytes = max(processed, minimumBilledBytes)
        let (mebibytes, remainder) = bytes.quotientAndRemainder(dividingBy: mebibyte)
        return (remainder == 0 ? mebibytes : mebibytes + 1).multipliedReportingOverflow(by: mebibyte).partialValue
    }

    /// Rules, in order: per-query limit, then the sandbox or billed free-tier checks.
    static func evaluate(queryEstimates: [Int64], monthToDate: Int64, billing: BillingStatus, policy: CostPolicy) -> CostDecision {
        // BigQuery compares billed bytes against maximumBytesBilled, so check the billable size.
        if let largest = queryEstimates.max(), billableBytes(largest) > policy.maxBytesBilledPerQuery {
            return .blockedOverPerQueryLimit(estimatedBytes: largest, limit: policy.maxBytesBilledPerQuery)
        }
        let after = queryEstimates.reduce(max(monthToDate, 0)) { saturatingAdd($0, billableBytes($1)) }
        let free = policy.freeTierBytes
        let fraction = free > 0 ? Double(after) / Double(free) : .infinity
        let warns = Double(after) >= policy.warnFraction * Double(free)

        switch billing {
        case .noBilling:
            if after > free { return .sandboxLimitReached }
        case .billed, .unknown:
            if after > free {
                let over = after - max(monthToDate, free)
                return .needsConfirmation(estimatedCostUSD: costUSD(bytes: over, pricePerTiB: policy.pricePerTiB),
                                          usedFractionAfter: fraction)
            }
        }
        return warns ? .proceedWithWarning(usedFractionAfter: fraction) : .proceed
    }

    static func costUSD(bytes: Int64, pricePerTiB: Decimal) -> Decimal {
        guard bytes > 0 else { return 0 }
        return Decimal(bytes) / Decimal(tebibyte) * pricePerTiB
    }

    private static func saturatingAdd(_ a: Int64, _ b: Int64) -> Int64 {
        let (sum, overflow) = a.addingReportingOverflow(b)
        return overflow ? .max : sum
    }
}
