import SwiftUI

/// Editors for one parameter's default and conditional values.
struct ParameterDetailView: View {
    let model: RemoteConfigModel
    let parameterKey: String

    private var template: RemoteConfigTemplate? { model.templates.state.value }
    private var parameter: RemoteConfigParameter? { template?.parameters.first { $0.key == parameterKey } }
    private var hasEdits: Bool { model.edits.keys.contains { $0.parameterKey == parameterKey } }

    var body: some View {
        Group {
            if let parameter {
                Form {
                    if let description = parameter.description, !description.isEmpty {
                        Section { Text(description).foregroundStyle(.secondary) }
                    }
                    Section {
                        valueRow(parameter, condition: nil, current: parameter.defaultValue)
                    } header: {
                        Text("Default")
                    }
                    ForEach(parameter.conditionalValues, id: \.condition) { conditional in
                        Section {
                            valueRow(parameter, condition: conditional.condition, current: conditional.value)
                        } header: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(remoteConfigTag: template?.conditions.first { $0.name == conditional.condition }?.tagColor))
                                    .frame(width: 10, height: 10)
                                    .accessibilityHidden(true)
                                Text(conditional.condition)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            } else {
                ContentUnavailableView("Parameter not found", systemImage: "questionmark.folder",
                                       description: Text("It may have been removed in the console."))
            }
        }
        .navigationTitle(parameterKey)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasEdits {
                ToolbarItem(placement: .primaryAction) {
                    Button("Revert") { model.revert(parameterKey: parameterKey) }
                }
            }
        }
    }

    @ViewBuilder private func valueRow(_ parameter: RemoteConfigParameter, condition: String?,
                                       current: RemoteConfigValue?) -> some View {
        let slot = RemoteConfigSlot(parameterKey: parameter.key, condition: condition)
        if let current {
            ValueEditor(model: model, slot: slot, valueType: parameter.valueType, current: current)
        } else {
            Text("No default value").foregroundStyle(.secondary)
        }
    }
}

private struct ValueEditor: View {
    let model: RemoteConfigModel
    let slot: RemoteConfigSlot
    let valueType: RemoteConfigValueType
    let current: RemoteConfigValue

    /// Whether the text is laid out as JSON.
    private let showsJSON: Bool

    /// What the user last typed, valid or not.
    @State private var text: String
    /// True while the user is giving the slot an explicit value, even before valid text is staged.
    @State private var isExplicit: Bool
    /// Set when the editor itself unstages invalid text, so that change isn't mistaken for an external one.
    @State private var didUnstage = false

    init(model: RemoteConfigModel, slot: RemoteConfigSlot, valueType: RemoteConfigValueType, current: RemoteConfigValue) {
        self.model = model
        self.slot = slot
        self.valueType = valueType
        self.current = current
        let effective = model.edit(for: slot)?.new ?? current
        // A string parameter holding a JSON object or array reads better laid out too.
        let showsJSON = valueType == .json || (valueType == .string && {
            if case .value(let s) = model.edit(for: slot)?.base ?? current { JSONText.isContainer(s) } else { false }
        }())
        self.showsJSON = showsJSON
        _text = State(initialValue: {
            guard case .value(let s) = effective else { return "" }
            return showsJSON ? JSONText.display(s) : s
        }())
        _isExplicit = State(initialValue: { if case .value = effective { true } else { false } }())
    }

    private var edit: RemoteConfigEdit? { model.edit(for: slot) }
    private var effective: RemoteConfigValue { edit?.new ?? current }

    /// The text that would be staged: numbers ignore surrounding whitespace, and laid-out JSON
    /// goes back to the stored value's layout.
    private func staged(_ text: String) -> String {
        if showsJSON {
            let base: String? = if case .value(let s) = edit?.base ?? current { s } else { nil }
            return JSONText.staging(text, base: base)
        }
        return valueType == .number ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
    }

    private func shown(_ value: String) -> String {
        showsJSON ? JSONText.display(value) : value
    }

    private var isValid: Bool { valueType.accepts(staged(text)) }

    var body: some View {
        if case .managed(let manager) = effective {
            Text(manager.label).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("Use in-app default", isOn: Binding(get: { !isExplicit }, set: { setInAppDefault($0) }))
                if isExplicit {
                    editor
                }
                if case .changed? = edit?.conflict {
                    conflictLabel("Changed in the console. Review before publishing.")
                } else if case .removed? = edit?.conflict {
                    conflictLabel("Removed in the console.")
                }
            }
            .onChange(of: effective) { _, value in
                if didUnstage {
                    didUnstage = false
                    return
                }
                // An external change (revert, use theirs, refresh, publish) replaces whatever is typed.
                if case .value(let s) = value {
                    isExplicit = true
                    if s != staged(text) { text = shown(s) }
                } else if value == .inAppDefault {
                    isExplicit = false
                }
            }
        }
    }

    private func conflictLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(.orange)
    }

    @ViewBuilder private var editor: some View {
        switch valueType {
        case .boolean:
            Toggle("Value", isOn: Binding(
                get: { text == "true" },
                set: { text = $0 ? "true" : "false"; stageText() }))
        case .number:
            TextField("Number", text: textBinding)
                .keyboardType(.numbersAndPunctuation)
                .font(.body.monospacedDigit())
            invalidMessage("Not a valid number")
        case .json:
            jsonField("JSON")
            invalidMessage("Not valid JSON")
        case .string:
            if showsJSON {
                jsonField("Value")
            } else {
                TextField("Value", text: textBinding, axis: .vertical)
            }
        }
    }

    private func jsonField(_ title: String) -> some View {
        TextField(title, text: textBinding, axis: .vertical)
            .font(.callout.monospaced())
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    @ViewBuilder private func invalidMessage(_ message: String) -> some View {
        if !isValid {
            Text(message).font(.footnote).foregroundStyle(.red)
        }
    }

    private var textBinding: Binding<String> {
        Binding(get: { text }, set: { text = $0; stageText() })
    }

    private func stageText() {
        if isValid {
            model.stage(slot, .value(staged(text)))
        } else if let base = edit?.base ?? Optional(current) {
            // Never leave an earlier valid value staged under a field that shows an error.
            if edit != nil { didUnstage = true }
            model.stage(slot, base)
        }
    }

    private func setInAppDefault(_ on: Bool) {
        isExplicit = !on
        if on {
            model.stage(slot, .inAppDefault)
        } else if isValid {
            model.stage(slot, .value(staged(text)))
        } else if case .value(let base) = edit?.base ?? current {
            text = shown(base)
            model.stage(slot, .value(base))
        } else if valueType == .string {
            text = ""
            model.stage(slot, .value(""))
        } else if valueType == .boolean {
            text = "false"
            model.stage(slot, .value("false"))
        }
        // Number and JSON show the empty field; nothing is staged until the text is valid.
    }
}

extension Color {
    /// Maps a Remote Config condition tag colour; unknown or missing colours are gray.
    init(remoteConfigTag name: String?) {
        switch name {
        case "BLUE": self = .blue
        case "BROWN": self = .brown
        case "CYAN": self = .cyan
        case "DEEP_ORANGE": self = Color(red: 1.0, green: 0.34, blue: 0.13)
        case "GREEN": self = .green
        case "INDIGO": self = .indigo
        case "LIME": self = Color(red: 0.68, green: 0.84, blue: 0.0)
        case "ORANGE": self = .orange
        case "PINK": self = .pink
        case "PURPLE": self = .purple
        case "TEAL": self = .teal
        default: self = .gray
        }
    }
}

#if DEBUG
#Preview("Detail, boolean") {
    PreviewRemoteConfigHost { model in
        NavigationStack { ParameterDetailView(model: model, parameterKey: "show_new_paywall") }
    }
    .environment(PreviewData.services())
}

#Preview("Detail, JSON") {
    PreviewRemoteConfigHost { model in
        NavigationStack { ParameterDetailView(model: model, parameterKey: "theme") }
    }
    .environment(PreviewData.services())
}
#endif
