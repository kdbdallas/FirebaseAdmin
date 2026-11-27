import Foundation
import SwiftData

enum PersistenceController {
    static let modelTypes: [any PersistentModel.Type] = [
        FavoriteProject.self, RecentProject.self, SavedTopic.self, SentMessage.self, UsageEntry.self,
    ]

    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        let schema = Schema(modelTypes)
        let configuration = inMemory
            ? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            : ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
