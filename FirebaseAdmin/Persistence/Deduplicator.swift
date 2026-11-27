import Foundation
import SwiftData

/// CloudKit cannot enforce uniqueness, so duplicates created on different devices are merged here.
enum Deduplicator {
    static func run(in context: ModelContext) throws {
        try prune(try context.fetch(FetchDescriptor<FavoriteProject>()),
                  key: { "\($0.accountEmail)\u{0}\($0.projectID)" }, keep: { $0.createdAt < $1.createdAt }, in: context)
        try prune(try context.fetch(FetchDescriptor<RecentProject>()),
                  key: { "\($0.accountEmail)\u{0}\($0.projectID)" }, keep: { $0.lastOpened > $1.lastOpened }, in: context)
        try prune(try context.fetch(FetchDescriptor<SavedTopic>()),
                  key: { "\($0.projectID)\u{0}\($0.name)" }, keep: { $0.createdAt < $1.createdAt }, in: context)
        if context.hasChanges { try context.save() }
    }

    /// `keep(a, b)` returns true when `a` should be preferred over `b`.
    private static func prune<T: PersistentModel>(
        _ items: [T], key: (T) -> String, keep: (T, T) -> Bool, in context: ModelContext
    ) throws {
        for group in Dictionary(grouping: items, by: key).values where group.count > 1 {
            var winner = group[0]
            for item in group.dropFirst() where keep(item, winner) { winner = item }
            for item in group where item !== winner { context.delete(item) }
        }
    }
}
