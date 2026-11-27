import SwiftData
import SwiftUI

@main
struct FirebaseAdminApp: App {
    @State private var services: AppServices
    private let container: ModelContainer
    /// False when the CloudKit-backed store could not be opened; the sidebar then shows a note.
    let syncAvailable: Bool

    init() {
        #if DEBUG
        // `-PreviewData` (Debug only) runs the shell on sample accounts and projects, for layout
        // checks without a Google client ID.
        if ProcessInfo.processInfo.arguments.contains("-PreviewData") {
            _services = State(initialValue: PreviewData.services())
            container = PreviewData.container()
            syncAvailable = false
            return
        }
        #endif
        _services = State(initialValue: AppServices.live())
        let inMemory = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        let result = PersistenceController.makeContainerWithFallback(inMemory: inMemory)
        container = result.container
        syncAvailable = result.syncAvailable
        try? Deduplicator.run(in: ModelContext(container))
    }

    var body: some Scene {
        WindowGroup {
            RootView(syncAvailable: syncAvailable)
                .environment(services)
        }
        .modelContainer(container)
    }
}
