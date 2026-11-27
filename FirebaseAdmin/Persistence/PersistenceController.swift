import Foundation
import OSLog
import SwiftData

enum PersistenceController {
    private static let logger = Logger(subsystem: "FirebaseAdmin", category: "Persistence")

    static let modelTypes: [any PersistentModel.Type] = [
        FavoriteProject.self, RecentProject.self, SavedTopic.self, SentMessage.self, UsageEntry.self,
    ]

    static func makeContainer(inMemory: Bool) throws -> ModelContainer {
        try makeContainer(inMemory ? .memory : .cloudKit)
    }

    /// Tries CloudKit-backed storage, then a local-only store, then an in-memory store.
    /// `syncAvailable` is false whenever the CloudKit-backed store could not be opened.
    static func makeContainerWithFallback(inMemory: Bool = false) -> (container: ModelContainer, syncAvailable: Bool) {
        if inMemory, let container = try? makeContainer(.memory) { return (container, false) }
        // The .localOnly attempt deliberately opens the same default store file as .cloudKit (no
        // distinct name/URL): local writes made while sync is unavailable then sync once CloudKit
        // works again. If the file itself is the problem, the local attempt fails too and the
        // chain falls through to in-memory.
        let attempts: [(Mode, Bool)] = [(.cloudKit, true), (.localOnly, false), (.memory, false)]
        for (mode, sync) in attempts {
            do {
                return (try makeContainer(mode), sync)
            } catch {
                logger.error("Container creation failed (\(String(describing: mode))): \(error)")
            }
        }
        // In-memory creation with a fixed schema cannot reasonably fail.
        fatalError("Unable to create any model container")
    }

    enum Mode { case cloudKit, localOnly, memory }

    static func makeContainer(_ mode: Mode) throws -> ModelContainer {
        let schema = Schema(modelTypes)
        let configuration: ModelConfiguration
        switch mode {
        case .cloudKit: configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .automatic)
        case .localOnly: configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        case .memory: configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, configurations: [configuration])
    }
}
