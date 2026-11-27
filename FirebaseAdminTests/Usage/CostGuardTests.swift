import Foundation
import Testing
@testable import FirebaseAdmin

@Suite struct CostGuardTests {
    let tib: Int64 = 1_099_511_627_776, mib: Int64 = 1_048_576

    @Test func billableBytesMinimumAndRounding() {
        #expect(CostGuard.billableBytes(0) == 10 * mib)
        #expect(CostGuard.billableBytes(10 * mib + 1) == 11 * mib)
        #expect(CostGuard.billableBytes(10 * mib) == 10 * mib)
        #expect(CostGuard.billableBytes(tib) == tib)
        #expect(CostGuard.billableBytes(-5) == 10 * mib)
    }

    @Test func proceedUnderWarning() {
        #expect(CostGuard.evaluate(queryEstimates: [100 * mib], monthToDate: 0, billing: .billed(accountID: "A"), policy: .init()) == .proceed)
    }

    @Test func warnAtEightyPercent() {
        let decision = CostGuard.evaluate(queryEstimates: [10 * mib], monthToDate: Int64(Double(tib) * 0.8),
                                          billing: .billed(accountID: "A"), policy: .init())
        guard case let .proceedWithWarning(fraction) = decision else { Issue.record("got \(decision)"); return }
        #expect(fraction >= 0.8 && fraction < 0.81)
    }

    @Test func sandboxWarnsBelowTheLimit() {
        let decision = CostGuard.evaluate(queryEstimates: [10 * mib], monthToDate: Int64(Double(tib) * 0.9),
                                          billing: .noBilling, policy: .init())
        guard case .proceedWithWarning = decision else { Issue.record("got \(decision)"); return }
    }

    @Test func confirmationCostsOnlyTheOverage() {
        // mtd = free - 512 GiB, query 1 TiB → overage 512 GiB = 0.5 TiB → $3.125
        let d = CostGuard.evaluate(queryEstimates: [tib], monthToDate: tib - tib / 2, billing: .unknown,
                                   policy: .init(maxBytesBilledPerQuery: 2 * tib))
        guard case let .needsConfirmation(usd, fraction) = d else { Issue.record("got \(d)"); return }
        #expect(usd == Decimal(string: "3.125"))
        #expect(fraction == 1.5)
    }

    @Test func confirmationAlreadyOverFreeTierCostsTheWholeLoad() {
        // Already 0.5 TiB over the free tier: the whole 0.25 TiB of this load is billable.
        let d = CostGuard.evaluate(queryEstimates: [tib / 4], monthToDate: tib + tib / 2, billing: .billed(accountID: "A"),
                                   policy: .init(maxBytesBilledPerQuery: 2 * tib))
        guard case let .needsConfirmation(usd, _) = d else { Issue.record("got \(d)"); return }
        #expect(usd == Decimal(string: "1.5625"))
    }

    @Test func estimatesAreSummedAsBillableBytes() {
        // Four tiny queries bill 10 MiB each, which tips usage just past the free tier.
        let d = CostGuard.evaluate(queryEstimates: [1, 1, 1, 1], monthToDate: tib - 39 * mib,
                                   billing: .billed(accountID: "A"), policy: .init())
        guard case .needsConfirmation = d else { Issue.record("got \(d)"); return }
    }

    @Test func sandboxNeverAsksToPay() {
        #expect(CostGuard.evaluate(queryEstimates: [tib], monthToDate: tib / 2, billing: .noBilling,
                                   policy: .init(maxBytesBilledPerQuery: 2 * tib)) == .sandboxLimitReached)
    }

    @Test func perQueryLimitWinsFirst() {
        #expect(CostGuard.evaluate(queryEstimates: [11_000_000_000], monthToDate: 0, billing: .noBilling, policy: .init())
                == .blockedOverPerQueryLimit(estimatedBytes: 11_000_000_000, limit: 10_000_000_000))
    }

    @Test func costUSD() {
        #expect(CostGuard.costUSD(bytes: tib, pricePerTiB: 6.25) == Decimal(string: "6.25"))
        #expect(CostGuard.costUSD(bytes: 0, pricePerTiB: 6.25) == 0)
        #expect(CostGuard.costUSD(bytes: -1, pricePerTiB: 6.25) == 0)
    }

    @Test func policyDefaults() {
        let p = CostPolicy()
        #expect(p.freeTierBytes == tib)
        #expect(p.pricePerTiB == Decimal(string: "6.25"))
        #expect(p.maxBytesBilledPerQuery == 10_000_000_000)
        #expect(p.warnFraction == 0.8)
    }
}

@Suite struct UsageSettingsTests {
    private func freshDefaults() -> UserDefaults {
        let suite = "UsageSettingsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func defaultsWhenUnset() {
        #expect(UsageSettings(defaults: freshDefaults()).policy == CostPolicy())
    }

    @Test func roundTripsThroughUserDefaultsKeys() {
        let defaults = freshDefaults()
        let settings = UsageSettings(defaults: defaults)
        settings.pricePerTiB = Decimal(string: "5.5")!
        settings.maxBytesBilledPerQuery = 100_000_000_000
        #expect(defaults.double(forKey: "pricePerTiB") == 5.5)
        #expect(defaults.integer(forKey: "maxBytesBilledPerQuery") == 100_000_000_000)
        let policy = UsageSettings(defaults: defaults).policy
        #expect(policy.pricePerTiB == Decimal(string: "5.5"))
        #expect(policy.maxBytesBilledPerQuery == 100_000_000_000)
        #expect(policy.freeTierBytes == CostPolicy().freeTierBytes)
    }

    @Test func invalidStoredValuesFallBackToDefaults() {
        let defaults = freshDefaults()
        defaults.set(-1.0, forKey: "pricePerTiB")
        defaults.set(0, forKey: "maxBytesBilledPerQuery")
        #expect(UsageSettings(defaults: defaults).policy == CostPolicy())
        defaults.set("7.5", forKey: "pricePerTiB")
        #expect(UsageSettings(defaults: defaults).pricePerTiB == Decimal(string: "7.5"))
    }
}
