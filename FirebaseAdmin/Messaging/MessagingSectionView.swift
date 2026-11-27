import SwiftData
import SwiftUI

/// Builds the section's model (it needs the environment's context and account client) and shows the composer.
struct MessagingSectionView: View {
    let project: FirebaseProject
    let accountID: String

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
            model = MessagingModel(service: MessagingService(client: services.client(for: accountID)),
                                   projectID: project.id, context: context)
        }
    }
}
