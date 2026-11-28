import SwiftUI

/// The Remote Config section. The model comes from `cache`, owned by the project view, so staged
/// edits survive section switches.
struct RemoteConfigView: View {
    let project: FirebaseProject
    let accountID: String
    let cache: RemoteConfigModelCache

    @Environment(AppServices.self) private var services
    @State private var model: RemoteConfigModel?

    init(project: FirebaseProject, accountID: String, cache: RemoteConfigModelCache) {
        self.project = project
        self.accountID = accountID
        self.cache = cache
    }

    var body: some View {
        Group {
            if let model {
                RemoteConfigContent(model: model)
            } else {
                ProgressView()
            }
        }
        .onAppear {
            guard model == nil else { return }
            model = cache.model(accountID: accountID, projectID: project.id) {
                RemoteConfigModel(service: RemoteConfigService(client: services.client(for: accountID)),
                                  projectID: project.id)
            }
        }
    }
}

/// Loading, error, empty and list states for a model (also used by previews).
struct RemoteConfigContent: View {
    let model: RemoteConfigModel

    @State private var search = ""
    @State private var isReviewing = false
    @State private var toast: String?

    var body: some View {
        content
            .task {
                if case .idle = model.templates.state { await model.refresh() }
            }
            .sheet(isPresented: $isReviewing, onDismiss: { model.closeReview() }) {
                RemoteConfigReviewSheet(model: model)
            }
            .onChange(of: model.pendingCount) { _, count in
                guard count == 0, isReviewing else { return }
                // A publish closes the review in the same step; a still-open review means a
                // rebase dropped every edit because the console already holds them.
                if model.review != .closed { show("Your changes are already live.") }
                isReviewing = false
            }
            .onChange(of: model.review) { _, review in
                if review == .closed { isReviewing = false }
            }
            .onChange(of: model.lastPublishedVersion) { _, version in
                if let version { show("Published version \(version)") }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Label(toast, systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .task(id: toast) {
                guard toast != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { withAnimation { toast = nil } }
            }
            .animation(.default, value: toast)
    }

    private func show(_ text: String) {
        toast = text
        AccessibilityNotification.Announcement(text).post()
    }

    @ViewBuilder private var content: some View {
        switch model.templates.state {
        case .idle, .loading:
            ProgressView("Loading Remote Config…").frame(maxWidth: .infinity, maxHeight: .infinity)
        case let .failed(error):
            ErrorStateView(error: error, feature: "Remote Config") { Task { await model.refresh() } }
        case let .loaded(template):
            if template.parameters.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        refreshBanner
                        ContentUnavailableView(
                            "No Remote Config parameters", systemImage: "slider.horizontal.3",
                            description: Text("Create parameters in the Firebase console, then pull to refresh."))
                    }
                }
                .refreshable { await model.refresh() }
            } else {
                list(template)
            }
        }
    }

    @ViewBuilder private var refreshBanner: some View {
        if let error = model.templates.refreshError {
            RefreshErrorBanner(error: error) { Task { await model.refresh() } }
        }
    }

    private func list(_ template: RemoteConfigTemplate) -> some View {
        let matches = template.parameters.filter {
            search.isEmpty || $0.key.localizedCaseInsensitiveContains(search)
        }
        return List {
            if let error = model.templates.refreshError {
                RefreshErrorBanner(error: error) { Task { await model.refresh() } }
                    .listRowInsets(EdgeInsets())
            }
            if let header = Self.header(for: template.version) {
                Section { Text(header).font(.footnote).foregroundStyle(.secondary) }
            }
            if matches.isEmpty {
                ContentUnavailableView.search(text: search)
            }
            ForEach(Self.sections(matches), id: \.title) { section in
                Section(section.title) {
                    ForEach(section.parameters) { parameter in
                        NavigationLink {
                            ParameterDetailView(model: model, parameterKey: parameter.key)
                        } label: {
                            ParameterRow(model: model, parameter: parameter)
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .refreshable { await model.refresh() }
        .safeAreaInset(edge: .bottom) {
            if model.pendingCount > 0 {
                PublishBar(model: model) {
                    isReviewing = true
                    Task { await model.openReview() }
                }
            }
        }
    }

    /// Named groups first (in template order), then the ungrouped parameters.
    static func sections(_ parameters: [RemoteConfigParameter]) -> [(title: String, parameters: [RemoteConfigParameter])] {
        var names: [String] = []
        for p in parameters {
            if let g = p.group, !names.contains(g) { names.append(g) }
        }
        var result = names.map { name in (title: name, parameters: parameters.filter { $0.group == name }) }
        let ungrouped = parameters.filter { $0.group == nil }
        if !ungrouped.isEmpty { result.append((title: "Parameters", parameters: ungrouped)) }
        return result
    }

    static func header(for version: RemoteConfigVersion?) -> String? {
        guard let version else { return nil }
        let when = version.updateTime.map { $0.formatted(.relative(presentation: .named)) }
        switch (version.updateUserEmail, when) {
        case let (email?, when?): return "Last published by \(email), \(when)"
        case let (email?, nil): return "Last published by \(email)"
        case let (nil, when?): return "Last published \(when)"
        case (nil, nil): return nil
        }
    }
}

extension RemoteConfigValue {
    /// How a value reads in lists and the review ("In-app default" for that case).
    var displayText: String {
        switch self {
        case .value(let s): s.isEmpty ? "Empty string" : s
        case .inAppDefault: "In-app default"
        case .managed(let m): m.label
        }
    }
}

func changesText(_ n: Int) -> String { n == 1 ? "1 change" : "\(n) changes" }

private struct ParameterRow: View {
    let model: RemoteConfigModel
    let parameter: RemoteConfigParameter

    var body: some View {
        let edits = model.edits.values.filter { $0.slot.parameterKey == parameter.key }
        let defaultSlot = RemoteConfigSlot(parameterKey: parameter.key, condition: nil)
        let shown = model.edit(for: defaultSlot)?.new ?? parameter.defaultValue
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(parameter.key).font(.body.monospaced()).lineLimit(1)
                Text(shown?.displayText ?? "No default value")
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                if !parameter.conditionalValues.isEmpty {
                    Text("+\(parameter.conditionalValues.count) \(parameter.conditionalValues.count == 1 ? "condition" : "conditions")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if edits.contains(where: { $0.conflict != nil }) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("Changed in the console")
            } else if !edits.isEmpty {
                Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                    .accessibilityLabel("Has unpublished changes")
            }
        }
    }
}

private struct PublishBar: View {
    let model: RemoteConfigModel
    let review: () -> Void

    @State private var confirmDiscard = false

    var body: some View {
        let count = model.pendingCount
        HStack(spacing: 12) {
            Button("Discard", role: .destructive) { confirmDiscard = true }
                .buttonStyle(.bordered)
            Button("Publish \(changesText(count))", action: review)
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
        .confirmationDialog("Discard \(changesText(count))?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard \(changesText(count))", role: .destructive) { model.discardAll() }
        }
    }
}

#if DEBUG
#Preview("Remote Config list") {
    PreviewRemoteConfigHost { model in
        NavigationStack { RemoteConfigContent(model: model).navigationTitle("Remote Config") }
    }
    .environment(PreviewData.services())
}

#Preview("Remote Config list, edited") {
    PreviewRemoteConfigHost(staged: true) { model in
        NavigationStack { RemoteConfigContent(model: model).navigationTitle("Remote Config") }
    }
    .environment(PreviewData.services())
}
#endif
