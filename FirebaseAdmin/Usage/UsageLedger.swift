import Foundation
import SwiftData

/// Append-only ledger of BigQuery bytes billed; the monthly total is the sum of entries,
/// so CloudKit sync never produces conflicting writes. Months follow US Pacific time.
enum UsageLedger {
    private static let pacific = TimeZone(identifier: "America/Los_Angeles")!

    static func monthKey(for date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = pacific
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }

    @MainActor
    static func monthToDate(ledgerKey: String, at date: Date, in context: ModelContext) throws -> Int64 {
        let month = monthKey(for: date)
        let descriptor = FetchDescriptor<UsageEntry>(
            predicate: #Predicate { $0.ledgerKey == ledgerKey && $0.monthKey == month })
        return try context.fetch(descriptor).reduce(0) { $0 + $1.bytesBilled }
    }

    @MainActor
    static func record(ledgerKey: String, projectID: String, bytes: Int64, at date: Date, in context: ModelContext) throws {
        context.insert(UsageEntry(ledgerKey: ledgerKey, monthKey: monthKey(for: date),
                                  bytesBilled: bytes, projectID: projectID, date: date))
        try context.save()
    }
}
