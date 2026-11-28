import SwiftUI

/// One overview row broken down, one dimension at a time.
struct BreakdownView: View {
    let context: DrillContext
    let subject: DrillSubject
    let accountID: String

    @Environment(AppServices.self) private var services
    @State private var model: BreakdownModel?

    var body: some View {
        Group {
            if let model {
                BreakdownContent(model: model)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(subject.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard model == nil else { return }
            model = BreakdownModel(service: AnalyticsService(client: services.client(for: accountID)),
                                   context: context, subject: subject, quotaBoard: services.quotaBoard)
        }
    }
}

private struct BreakdownContent: View {
    @Bindable var model: BreakdownModel

    var body: some View {
        List {
            if let error = model.refreshError(for: model.selected) {
                RefreshErrorBanner(error: error) { Task { await model.refresh() } }
                    .listRowInsets(EdgeInsets())
            }
            if let warning = model.quotaWarning {
                Section { QuotaBanner(message: warning) }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(total).font(.title2.weight(.semibold)).monospacedDigit()
                    Text("\(model.context.range.label) · \(model.context.streamLabel)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            Section {
                picker
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section(model.selected.metric(for: model.subject.kind).caption) {
                rows
            }
        }
        .task(id: model.selected) { await model.load(model.selected) }
        .task { await model.loadCustomDimensions() }
        .refreshable { await model.refresh() }
    }

    private var total: String {
        let caption = model.subject.kind.totalCaption
        let noun = model.subject.total == 1 ? String(caption.dropLast()) : caption
        return "\(model.subject.total.formatted()) \(noun)"
    }

    private var picker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.options, id: \.self) { option in
                        Chip(option.label, isSelected: option == model.selected) { model.selected = option }
                            .id(option)
                    }
                }
            }
            .onChange(of: model.selected) { _, new in
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    @ViewBuilder private var rows: some View {
        switch model.state(for: model.selected) {
        case .idle, .loading:
            ProgressView().frame(maxWidth: .infinity)
        case let .failed(error):
            ErrorStateView(error: error, feature: ProjectSection.analytics.feature) {
                let selected = model.selected
                Task { await model.load(selected) }
            }
        case let .loaded(result):
            if result.rows.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
            } else {
                ForEach(result.rows) { row in
                    LabeledContent {
                        Text(row.count.formatted()).monospacedDigit()
                    } label: {
                        Text(row.title).lineLimit(2)
                        if let subtitle = row.subtitle {
                            Text(subtitle).lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private var emptyText: String {
        if case .custom = model.selected { "No values for this event" } else { "No data for this period" }
    }
}

#if DEBUG
private struct BreakdownPreview: View {
    let subject: DrillSubject

    var body: some View {
        NavigationStack {
            BreakdownView(context: DrillContext(propertyID: "123456789", projectID: PreviewData.projects[0].id,
                                                projectName: PreviewData.projects[0].displayName, range: .last28,
                                                streamID: nil, streamLabel: "All streams"),
                          subject: subject, accountID: PreviewData.accounts[0].id)
        }
        .environment(PreviewData.services())
    }
}

#Preview("Breakdown, event screens") {
    BreakdownPreview(subject: DrillSubject(kind: .event, name: "screen_view", total: 482_100))
}
#Preview("Breakdown, platform events") {
    BreakdownPreview(subject: DrillSubject(kind: .platform, name: "iOS", total: 8_100))
}
#endif
