import SwiftData
import SwiftUI

@main
struct FirebaseAdminApp: App {
    @State private var services = AppServices.live()
    private let container: ModelContainer
    /// False when the CloudKit-backed store could not be opened (Task 8 shows a note).
    let syncAvailable: Bool

    init() {
        let inMemory = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let result = PersistenceController.makeContainerWithFallback(inMemory: inMemory)
        container = result.container
        syncAvailable = result.syncAvailable
        try? Deduplicator.run(in: ModelContext(container))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
        }
        .modelContainer(container)
    }
}
