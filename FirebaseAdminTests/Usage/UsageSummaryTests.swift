import Foundation
import Testing
@testable import FirebaseAdmin

private func entry(_ key: String, _ month: String, _ bytes: Int64) -> UsageEntry {
    UsageEntry(ledgerKey: key, monthKey: month, bytesBilled: bytes, projectID: "p")
}

@Suite struct UsageSummaryTests {
    private let tib: Int64 = 1_099_511_627_776

    @Test func aggregatesPerKeyForMonthOnly() {
        let s = UsageSummary.make(entries: [entry("billingAccounts/01AB23-CDEF", "2026-11", tib), entry("billingAccounts/01AB23-CDEF", "2026-11", tib / 2),
                                            entry("billingAccounts/01AB23-CDEF", "2026-10", tib), entry("sandbox:p3", "2026-11", tib * 2)],
                                  monthKey: "2026-11", policy: .init())
        #expect(s.rows.map(\.id) == ["sandbox:p3", "billingAccounts/01AB23-CDEF"])
        #expect(s.rows[1].estimatedCostUSD == Decimal(string: "3.125")); #expect(s.rows[1].label == "Billing account 01AB23…")
        #expect(s.rows[0].estimatedCostUSD == 0); #expect(s.rows[0].isSandbox)
        #expect(s.rows[1].bytes == tib + tib / 2)
        #expect(s.rows[1].fractionOfFree == 1.5)
    }

    /// Spec: at or above 80% of the free tier, the Usage screen shows a warning banner.
    @Test func warnsForTheFullestRowAtOrAboveTheWarningShare() {
        let below = UsageSummary.make(entries: [entry("billingAccounts/A", "2026-11", tib * 79 / 100)],
                                      monthKey: "2026-11", policy: .init())
        #expect(below.warning == nil)

        let s = UsageSummary.make(entries: [entry("billingAccounts/A", "2026-11", tib * 8 / 10),
                                            entry("sandbox:p", "2026-11", tib * 9 / 10),
                                            entry("unknown:q", "2026-11", tib / 10)],
                                  monthKey: "2026-11", policy: .init())
        #expect(s.warning?.id == "sandbox:p")
        #expect(s.warningMessage(policy: .init())?.hasPrefix("p (sandbox): This month: ") == true)
    }

    @Test func labelsSandboxAndUnknownKeys() {
        let s = UsageSummary.make(entries: [entry("sandbox:demo", "2026-11", 10), entry("unknown:other", "2026-11", 5)],
                                  monthKey: "2026-11", policy: .init())
        #expect(s.rows.map(\.label) == ["demo (sandbox)", "other (billing unknown)"])
    }

    @Test func unknownBillingIsCostedAsBilled() throws {
        let s = UsageSummary.make(entries: [entry("unknown:other", "2026-11", tib * 2)], monthKey: "2026-11", policy: .init())
        #expect(s.rows[0].estimatedCostUSD == Decimal(string: "6.25"))
        #expect(!s.rows[0].isSandbox)
    }

    @Test func costUsesPolicyPriceAndFreeTierBoundary() {
        let policy = CostPolicy(pricePerTiB: 10)
        let s = UsageSummary.make(entries: [entry("billingAccounts/AAAAAA", "2026-11", tib)], monthKey: "2026-11", policy: policy)
        #expect(s.rows[0].estimatedCostUSD == 0)
        #expect(s.rows[0].fractionOfFree == 1)
    }

    @Test func emptyWhenNothingInMonth() {
        let s = UsageSummary.make(entries: [entry("sandbox:p", "2026-10", 5)], monthKey: "2026-11", policy: .init())
        #expect(s.rows.isEmpty)
    }
}
