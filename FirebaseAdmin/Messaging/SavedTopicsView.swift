import SwiftData
import SwiftUI

struct SavedTopicsView: View {
    let projectID: String
    @Environment(\.modelContext) private var context
    @Query private var topics: [SavedTopic]
    @State private var newName = ""

    init(projectID: String) {
        self.projectID = projectID
        _topics = Query(filter: #Predicate<SavedTopic> { $0.projectID == projectID }, sort: \.name)
    }

    private var draftProblems: [DraftProblem] {
        MessageDraft(target: .topic(newName)).problems().filter { $0 == .invalidTopicName || $0 == .emptyTarget }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("New topic", text: $newName).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Add", action: add).disabled(!draftProblems.isEmpty)
                }
            }
            Section {
                ForEach(topics) { Text($0.name) }
                    .onDelete { offsets in
                        offsets.map { topics[$0] }.forEach(context.delete)
                        try? context.save()
                    }
            }
        }
        .navigationTitle("Saved topics")
    }

    private func add() {
        let name = MessageTarget.topic(newName).value
        guard !topics.contains(where: { $0.name == name }) else { newName = ""; return }
        context.insert(SavedTopic(projectID: projectID, name: name))
        try? context.save()
        newName = ""
    }
}
