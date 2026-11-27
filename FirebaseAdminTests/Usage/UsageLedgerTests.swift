import Foundation
import SwiftData
import Testing
@testable import FirebaseAdmin

func iso(_ string: String) -> Date {
    ISO8601DateFormatter().date(from: string)!
}

@MainActor
func inMemoryContext() throws -> ModelContext {
    ModelContext(try PersistenceController.makeContainer(inMemory: true))
}

@Suite struct UsageLedgerTests {
    @Test func monthKeyUsesPacificTime() {
        #expect(UsageLedger.monthKey(for: iso("2026-12-01T07:59:00Z")) == "2026-11")
        #expect(UsageLedger.monthKey(for: iso("2026-12-01T08:00:00Z")) == "2026-12")
        #expect(UsageLedger.monthKey(for: iso("2026-07-01T06:59:00Z")) == "2026-06") // PDT, UTC-7
    }

    @MainActor @Test func monthToDateSumsOnlyMatchingKeyAndMonth() throws {
        let ctx = try inMemoryContext()
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 100, at: iso("2026-11-02T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p2", bytes: 50, at: iso("2026-11-20T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 999, at: iso("2026-10-31T12:00:00Z"), in: ctx)
        try UsageLedger.record(ledgerKey: "sandbox:p3", projectID: "p3", bytes: 7, at: iso("2026-11-02T12:00:00Z"), in: ctx)
        #expect(try UsageLedger.monthToDate(ledgerKey: "billingAccounts/A", at: iso("2026-11-27T12:00:00Z"), in: ctx) == 150)
    }

    /// Spec: unknown billing counts as billed, to be safe. An unknown project might share any
    /// billing account (or be a sandbox), so its usage and the usage it is checked against are
    /// counted towards every billed free tier.
    @MainActor @Test func monthToDateCountsUnknownBillingConservatively() throws {
        let ctx = try inMemoryContext()
        let nov = iso("2026-11-02T12:00:00Z"), now = iso("2026-11-27T12:00:00Z")
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 100, at: nov, in: ctx)
        try UsageLedger.record(ledgerKey: "sandbox:p3", projectID: "p3", bytes: 7, at: nov, in: ctx)
        try UsageLedger.record(ledgerKey: "unknown:p4", projectID: "p4", bytes: 20, at: nov, in: ctx)
        try UsageLedger.record(ledgerKey: "billingAccounts/A", projectID: "p1", bytes: 999, at: iso("2026-10-31T12:00:00Z"), in: ctx)

        // Unknown: every entry this month, whichever account or project it was recorded under.
        #expect(try UsageLedger.monthToDate(for: .unknown, projectID: "p5", at: now, in: ctx) == 127)
        // Billed: the account's entries plus every unknown entry.
        #expect(try UsageLedger.monthToDate(for: .billed(accountID: "A"), projectID: "p1", at: now, in: ctx) == 120)
        #expect(try UsageLedger.monthToDate(for: .billed(accountID: "B"), projectID: "p6", at: now, in: ctx) == 20)
        // Sandbox: only that project's own free tier.
        #expect(try UsageLedger.monthToDate(for: .noBilling, projectID: "p3", at: now, in: ctx) == 7)
    }
}
