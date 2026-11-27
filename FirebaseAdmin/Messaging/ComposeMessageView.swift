import SwiftData
import SwiftUI

private enum TargetKind: String, CaseIterable, Identifiable {
    case topic = "Topic", token = "Device token", condition = "Condition"
    var id: String { rawValue }
}

struct ComposeMessageView: View {
    @Bindable var model: MessagingModel
    let project: FirebaseProject

    @Query private var topics: [SavedTopic]
    @Query private var sent: [SentMessage]
    @State private var confirming = false
    @State private var topicNote: String?

    init(model: MessagingModel, project: FirebaseProject) {
        self.model = model
        self.project = project
        let id = project.id
        _topics = Query(filter: #Predicate<SavedTopic> { $0.projectID == id }, sort: \.name)
        _sent = Query(filter: #Predicate<SentMessage> { $0.projectID == id }, sort: \.sentAt, order: .reverse)
    }

    private var kind: Binding<TargetKind> {
        Binding(get: {
            switch model.draft.target {
            case .topic: .topic
            case .token: .token
            case .condition: .condition
            }
        }, set: { new in
            switch new {
            case .topic: model.draft.target = .topic("")
            case .token: model.draft.target = .token("")
            case .condition: model.draft.target = .condition("")
            }
        })
    }

    private var targetText: Binding<String> {
        Binding(get: {
            switch model.draft.target {
            case .topic(let s), .token(let s), .condition(let s): s
            }
        }, set: { text in
            switch model.draft.target {
            case .topic: model.draft.target = .topic(text)
            case .token: model.draft.target = .token(text)
            case .condition: model.draft.target = .condition(text)
            }
        })
    }

    private var problems: [DraftProblem] { model.draft.problems() }
    /// Problems only matter once the user has typed something, so a fresh form isn't covered in warnings.
    private var showProblems: Bool {
        let d = model.draft
        return !(d.target.value.isEmpty && d.title.isEmpty && d.body.isEmpty && d.data.isEmpty && d.imageURL.isEmpty)
    }

    var body: some View {
        Form {
            targetSection
            Section("Notification") {
                TextField("Title", text: $model.draft.title)
                TextField("Body", text: $model.draft.body, axis: .vertical).lineLimit(2...6)
                TextField("Image URL (https)", text: $model.draft.imageURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            dataSection
            Section {
                DisclosureGroup("iOS options") {
                    Toggle("Play sound", isOn: $model.draft.iosSound)
                    Toggle("Content available", isOn: $model.draft.iosContentAvailable)
                    Stepper(value: badgeValue, in: 0...999) {
                        Text(model.draft.iosBadge.map { "Badge: \($0)" } ?? "Badge: unchanged")
                    }
                    if model.draft.iosBadge != nil {
                        Button("Don't set badge") { model.draft.iosBadge = nil }
                    }
                }
                DisclosureGroup("Android options") {
                    Toggle("High priority", isOn: $model.draft.androidHighPriority)
                    TextField("Channel ID", text: $model.draft.androidChannelID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            if showProblems, !problems.isEmpty {
                Section {
                    ForEach(Array(problems.enumerated()), id: \.offset) { _, p in
                        Label(p.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.footnote)
                    }
                }
            }
            Section {
                Button("Test (validate only)") { Task { await model.test() } }
                    .disabled(!model.canTest)
                Button("Send…") { model.beginConfirmation(); confirming = true }
                    .disabled(problems.isEmpty == false || model.isSending)
                if model.isSending { ProgressView("Sending…") }
            } footer: {
                Text("Test asks Google to check the message without delivering it.")
            }
            resultSection
            Section {
                NavigationLink("Sent log (\(sent.count))") { SentLogView(projectID: project.id) }
                NavigationLink("Saved topics (\(topics.count))") { SavedTopicsView(projectID: project.id) }
            }
        }
        .sheet(isPresented: $confirming, onDismiss: { model.cancelConfirmation() }) {
            SendConfirmationView(projectName: project.displayName, projectID: project.id, draft: model.draft,
                                 acknowledged: $model.broadcastAcknowledged) {
                confirming = false
                Task { await model.send() }
            } onCancel: {
                model.cancelConfirmation()
                confirming = false
            }
        }
    }

    private var badgeValue: Binding<Int> {
        Binding(get: { model.draft.iosBadge ?? 0 }, set: { model.draft.iosBadge = $0 })
    }

    @ViewBuilder private var targetSection: some View {
        Section("Send to") {
            Picker("Target", selection: kind) {
                ForEach(TargetKind.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch model.draft.target {
            case .topic:
                HStack {
                    TextField("Topic name", text: targetText)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !topics.isEmpty {
                        Menu {
                            ForEach(topics) { t in Button(t.name) { model.draft.target = .topic(t.name) } }
                        } label: { Image(systemName: "list.bullet") }
                            .accessibilityLabel("Saved topics")
                    }
                }
                Button("Save topic") {
                    topicNote = model.saveCurrentTopic() ? "Saved." : "Not saved: invalid or already saved."
                }
                if let topicNote { Text(topicNote).font(.footnote).foregroundStyle(.secondary) }
            case .token:
                TextField("Device token", text: targetText, axis: .vertical).lineLimit(1...4)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            case .condition:
                TextField("'news' in topics && 'ios' in topics", text: targetText, axis: .vertical).lineLimit(1...3)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
        }
    }

    private var dataSection: some View {
        Section {
            ForEach($model.draft.data) { $pair in
                HStack {
                    TextField("Key", text: $pair.key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Divider()
                    TextField("Value", text: $pair.value).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .onDelete { model.draft.data.remove(atOffsets: $0) }
            Button("Add data field") { model.draft.data.append(DataPair()) }
        } header: { Text("Data") } footer: { Text("Values are always sent as text. Rows with an empty key are ignored.") }
    }

    @ViewBuilder private var resultSection: some View {
        switch model.lastResult {
        case .success(let name):
            Section {
                Label(model.lastWasValidation ? "Valid (not sent): \(name)" : "Sent: \(name)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green).textSelection(.enabled)
            }
        case .failure(let error):
            Section {
                ErrorStateView(error: error, feature: ProjectSection.messaging.feature, retryTitle: model.retryTitle) {
                    Task { await model.test() }
                }
                .frame(minHeight: 240)
            }
        case nil:
            EmptyView()
        }
    }
}
