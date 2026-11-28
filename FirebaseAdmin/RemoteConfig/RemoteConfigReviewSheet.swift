import SwiftUI

/// The last stop before changes reach real users: every staged change, conflicts to resolve and
/// Google's validation result.
struct RemoteConfigReviewSheet: View {
    let model: RemoteConfigModel

    @Environment(\.dismiss) private var dismiss
    @Environment(AppServices.self) private var services

    private var isPublishing: Bool { model.review == .publishing }

    var body: some View {
        NavigationStack {
            List {
                if model.conflictNotice {
                    Section {
                        Label(RemoteConfigModel.conflictNoticeText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                Section("Changes") {
                    if model.orderedEdits.isEmpty {
                        Text("No changes to publish").foregroundStyle(.secondary)
                    }
                    ForEach(model.orderedEdits, id: \.slot) { edit in
                        ReviewRow(model: model, edit: edit)
                    }
                }
                footer
            }
            .navigationTitle("Review changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        model.closeReview()
                        dismiss()
                    }
                    .disabled(isPublishing)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await model.publish() }
                    } label: {
                        if isPublishing { ProgressView() } else { Text("Publish").bold() }
                    }
                    .disabled(!model.canPublish || isPublishing)
                }
            }
        }
        .interactiveDismissDisabled(isPublishing)
    }

    private var email: String { services.accounts.activeAccount?.email ?? "this account" }

    @ViewBuilder private var footer: some View {
        Section {
            switch model.review {
            case .closed, .ready:
                if model.hasConflicts {
                    Text("Resolve the changes made in the console before publishing.").foregroundStyle(.secondary)
                }
            case .validating:
                ProgressView("Checking with Google…")
            case .publishing:
                ProgressView("Publishing…")
            case let .invalid(error):
                Text(ErrorPresentation(error, accountEmail: email, feature: "Remote Config").message)
                    .foregroundStyle(.red)
                if case .conflict = error {
                    Button("Reload") { Task { await model.refresh() } }
                }
            case let .failed(error):
                if case .permissionDenied = error {
                    Text("Your account can view Remote Config but can't publish it. Publishing needs the Remote Config Admin, Editor or Owner role.")
                        .foregroundStyle(.red)
                } else {
                    Text(ErrorPresentation(error, accountEmail: email, feature: "Remote Config").message)
                        .foregroundStyle(.red)
                }
            }
            if let reason = model.publishBlockedReason {
                Text(reason).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ReviewRow: View {
    let model: RemoteConfigModel
    let edit: RemoteConfigEdit

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(edit.slot.parameterKey).font(.body.monospaced())
            Text(edit.slot.condition ?? "Default").font(.caption).foregroundStyle(.secondary)
            Text("\(edit.base?.displayText ?? "Not set") → \(edit.new.displayText)")
                .font(.subheadline.monospaced())
            if let conflict = edit.conflict {
                conflictView(conflict)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func conflictView(_ conflict: RemoteConfigConflict) -> some View {
        switch conflict {
        case .changed(let remote):
            Label("Changed in the console to \(remote.displayText)", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
            HStack {
                // A managed value can't be kept over, so only the console's value is offered.
                if remote.isEditable {
                    Button("Keep mine") { resolve(keepMine: true) }.buttonStyle(.bordered)
                }
                Button("Use theirs") { resolve(keepMine: false) }.buttonStyle(.bordered)
            }
            .controlSize(.small)
        case .removed:
            Label("Removed in the console", systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
            Button("Use theirs") { resolve(keepMine: false) }
                .buttonStyle(.bordered).controlSize(.small)
        }
    }

    private func resolve(keepMine: Bool) {
        Task { await model.resolve(edit.slot, keepMine: keepMine) }
    }
}

#if DEBUG
#Preview("Review, conflict") {
    PreviewRemoteConfigHost(staged: true, conflict: true) { model in
        RemoteConfigReviewSheet(model: model)
            .task { await model.openReview() }
    }
    .environment(PreviewData.services())
}
#endif
