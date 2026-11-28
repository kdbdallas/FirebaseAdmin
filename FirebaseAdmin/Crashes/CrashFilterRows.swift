import SwiftUI

/// The version, device and OS chip rows, and what they currently filter to.
struct CrashFilterRows: View {
    let model: CrashFilterModel
    let showMore: (CrashFilterRow) -> Void

    private var rows: [CrashFilterRow] {
        CrashFilterRow.allCases.filter { !model.chips($0).isEmpty }
    }

    var body: some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(row.title).font(.footnote).foregroundStyle(.secondary)
                        chips(row)
                    }
                }
            }
        }
        if !model.filters.isEmpty {
            Section {
                HStack(spacing: 12) {
                    Text("Filtered to \(model.filters.summary)").font(.footnote)
                    Spacer(minLength: 8)
                    Button("Clear") { model.clear() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
    }

    private func chips(_ row: CrashFilterRow) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.chips(row)) { option in
                    Chip(option.value.label, detail: option.count?.formatted(),
                         isSelected: model.filters[row]?.label == option.id) {
                        model.toggle(option.value, in: row)
                    }
                }
                if model.allOptions(row).count > CrashFilterModel.chipLimit {
                    Chip("More", systemImage: "ellipsis", isSelected: false) { showMore(row) }
                }
            }
        }
    }
}

/// Every value of one filter row, searchable. Choosing one applies it and closes the sheet.
struct CrashFilterSheet: View {
    let model: CrashFilterModel
    let row: CrashFilterRow

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var options: [CrashFilterOption] {
        let all = model.allOptions(row)
        return search.isEmpty ? all : all.filter { $0.value.label.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List(options) { option in
                let isSelected = model.filters[row]?.label == option.id
                Button {
                    model.toggle(option.value, in: row)
                    dismiss()
                } label: {
                    HStack {
                        Text(option.value.label).foregroundStyle(.primary)
                        Spacer(minLength: 8)
                        if let count = option.count {
                            Text(count.formatted()).monospacedDigit().foregroundStyle(.secondary)
                        }
                        if isSelected {
                            Image(systemName: "checkmark").accessibilityHidden(true)
                        }
                    }
                }
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            .searchable(text: $search)
            .navigationTitle(row.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
