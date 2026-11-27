import Foundation
import SwiftData

/// CloudKit cannot enforce uniqueness, so duplicates created on different devices are merged here.
/// The survivor is chosen only from synced field values (date, then a canonical string of the
/// remaining fields), so every device keeps the same row regardless of fetch order.
enum Deduplicator {
    static func run(in context: ModelContext) throws {
        try prune(try context.fetch(FetchDescriptor<FavoriteProject>()),
                  key: { "\($0.accountEmail)\u{0}\($0.projectID)" },
                  rank: { ($0.createdAt, $0.displayName) }, earliestWins: true, in: context)
        try prune(try context.fetch(FetchDescriptor<RecentProject>()),
                  key: { "\($0.accountEmail)\u{0}\($0.projectID)" },
                  rank: { ($0.lastOpened, "\($0.displayName)\u{0}\($0.lastSection)") }, earliestWins: false, in: context)
        try prune(try context.fetch(FetchDescriptor<SavedTopic>()),
                  key: { "\($0.projectID)\u{0}\($0.name)" },
                  rank: { ($0.createdAt, "") }, earliestWins: true, in: context)
        if context.hasChanges { try context.save() }
    }

    private static func prune<T: PersistentModel>(
        _ items: [T], key: (T) -> String, rank: (T) -> (Date, String), earliestWins: Bool,
        in context: ModelContext
    ) throws {
        for group in Dictionary(grouping: items, by: key).values where group.count > 1 {
            // Ascending by (date, tiebreak string); the string tiebreak is always ascending.
            let sorted = group.sorted { a, b in
                let (da, sa) = rank(a), (db, sb) = rank(b)
                if da != db { return earliestWins ? da < db : da > db }
                return sa < sb
            }
            for item in sorted.dropFirst() { context.delete(item) }
        }
    }
}
