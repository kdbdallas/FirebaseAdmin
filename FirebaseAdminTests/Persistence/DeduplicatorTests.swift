import Foundation
import SwiftData
import Testing
@testable import FirebaseAdmin

@MainActor @Suite struct DeduplicatorTests {
    @Test func keepsEarliestFavoriteAndLatestRecent() throws {
        let ctx = try inMemoryContext()
        let t1 = Date(timeIntervalSince1970: 1_000)
        let t2 = Date(timeIntervalSince1970: 2_000)
        ctx.insert(FavoriteProject(accountEmail: "a@x.com", projectID: "p1", displayName: "P", createdAt: t2))
        ctx.insert(FavoriteProject(accountEmail: "a@x.com", projectID: "p1", displayName: "P", createdAt: t1))
        ctx.insert(RecentProject(accountEmail: "a@x.com", projectID: "p1", displayName: "P", lastOpened: t1))
        ctx.insert(RecentProject(accountEmail: "a@x.com", projectID: "p1", displayName: "P", lastOpened: t2))
        ctx.insert(SavedTopic(projectID: "p1", name: "news", createdAt: t2))
        ctx.insert(SavedTopic(projectID: "p1", name: "news", createdAt: t1))
        try ctx.save()

        try Deduplicator.run(in: ctx)

        let favorites = try ctx.fetch(FetchDescriptor<FavoriteProject>())
        let recents = try ctx.fetch(FetchDescriptor<RecentProject>())
        let topics = try ctx.fetch(FetchDescriptor<SavedTopic>())
        #expect(favorites.count == 1 && favorites[0].createdAt == t1)
        #expect(recents.count == 1 && recents[0].lastOpened == t2)
        #expect(topics.count == 1)
    }

    @Test func differentAccountsAreNotDuplicates() throws {
        let ctx = try inMemoryContext()
        ctx.insert(FavoriteProject(accountEmail: "a@x.com", projectID: "p1", displayName: "P"))
        ctx.insert(FavoriteProject(accountEmail: "b@x.com", projectID: "p1", displayName: "P"))
        try ctx.save()

        try Deduplicator.run(in: ctx)

        let favorites = try ctx.fetch(FetchDescriptor<FavoriteProject>())
        #expect(favorites.count == 2)
    }

    @Test func tiedFavoritesKeepSameSurvivorRegardlessOfInsertOrder() throws {
        let t = Date(timeIntervalSince1970: 1_000)
        var survivors: [String] = []
        for names in [["Alpha", "Beta"], ["Beta", "Alpha"]] {
            let ctx = try inMemoryContext()
            for name in names {
                ctx.insert(FavoriteProject(accountEmail: "a@x.com", projectID: "p1", displayName: name, createdAt: t))
            }
            try ctx.save()
            try Deduplicator.run(in: ctx)
            let favorites = try ctx.fetch(FetchDescriptor<FavoriteProject>())
            #expect(favorites.count == 1)
            survivors.append(favorites[0].displayName)
        }
        #expect(survivors[0] == survivors[1])
    }

    @Test func fallbackContainerInMemoryReportsSyncUnavailable() throws {
        let result = PersistenceController.makeContainerWithFallback(inMemory: true)
        #expect(result.syncAvailable == false)
    }
}
