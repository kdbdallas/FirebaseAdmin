import SwiftData
import SwiftUI

/// Builds the section's model (it needs the environment's context and account client) and shows the composer.
/// The model comes from `cache`, owned by the project view, so a draft survives section switches.
struct MessagingSectionView: View {
    let project: FirebaseProject
    let accountID: String
    let cache: MessagingModelCache

    @Environment(AppServices.self) private var services
    @Environment(\.modelContext) private var context
    @State private var model: MessagingModel?

    var body: some View {
        Group {
            if let model {
                ComposeMessageView(model: model, project: project)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard model == nil else { return }
            model = cache.model(accountID: accountID, projectID: project.id) {
                MessagingModel(service: MessagingService(client: services.client(for: accountID)),
                               projectID: project.id, context: context)
            }
        }
    }
}
