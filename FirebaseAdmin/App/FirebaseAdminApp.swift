import SwiftData
import SwiftUI

@main
struct FirebaseAdminApp: App {
    @State private var services = AppServices.live()
    private let container: ModelContainer

    init() {
        let inMemory = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        do {
            container = try PersistenceController.makeContainer(inMemory: inMemory)
        } catch {
            fatalError("Unable to create model container: \(error)")
        }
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
