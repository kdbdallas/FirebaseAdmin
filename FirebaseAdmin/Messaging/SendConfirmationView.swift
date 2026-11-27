import SwiftUI

struct SendConfirmationView: View {
    let projectName: String
    let projectID: String
    let draft: MessageDraft
    @Binding var acknowledged: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var audience: String {
        switch draft.target {
        case .topic(let t): "everyone subscribed to \(draft.target.value.isEmpty ? t : draft.target.value)"
        case .condition: "everyone matching this condition"
        case .token: ""
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Project") {
                    Text(projectName)
                    Text(projectID).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Section("Target") {
                    LabeledContent(draft.target.kind.capitalized, value: draft.target.value)
                }
                Section("Preview") {
                    if !draft.title.isEmpty { Text(draft.title).font(.headline) }
                    if !draft.body.isEmpty { Text(draft.body) }
                    if !draft.imageURL.isEmpty { Text(draft.imageURL).font(.caption).foregroundStyle(.secondary) }
                    let count = draft.data.filter { !$0.key.isEmpty }.count
                    if count > 0 { Text("\(count) data field\(count == 1 ? "" : "s")").font(.footnote).foregroundStyle(.secondary) }
                }
                if draft.target.isBroadcast {
                    Section {
                        Toggle("I understand this goes to \(audience)", isOn: $acknowledged)
                    } footer: {
                        Text("This is a real send to real devices.")
                    }
                }
            }
            .navigationTitle("Send message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send", action: onConfirm)
                        .disabled(draft.target.isBroadcast && !acknowledged)
                }
            }
        }
        .presentationDetents([.large])
    }
}
