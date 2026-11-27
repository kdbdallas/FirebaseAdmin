import SwiftUI

@main
struct FirebaseAdminApp: App {
    @State private var services = AppServices.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services)
        }
    }
}
