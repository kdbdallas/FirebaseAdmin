import SwiftUI

/// The changed lines of a JSON value, marked with − and + as well as colour.
struct JSONDiffView: View {
    let old: String?
    let new: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(JSONText.diff(old: old, new: new).enumerated()), id: \.offset) { _, line in
                switch line {
                case .same(let text): row(" ", text, color: nil, label: text)
                case .removed(let text): row("−", text, color: .red, label: "Removed: \(text)")
                case .added(let text): row("+", text, color: .green, label: "Added: \(text)")
                case .gap: row(" ", "⋯", color: nil, label: "Unchanged lines")
                }
            }
        }
        .font(.caption.monospaced())
        .padding(.vertical, 4)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 8))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ marker: String, _ text: String, color: Color?, label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(marker).bold().foregroundStyle(color ?? .secondary)
            Text(text).foregroundStyle(color == nil ? Color.secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 1)
        .background { Rectangle().fill(color?.opacity(0.18) ?? .clear) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

#if DEBUG
#Preview("JSON diff") {
    JSONDiffView(old: #"{"accent":"blue","limits":{"free":3,"pro":50},"beta":false}"#,
                 new: #"{"accent":"blue","limits":{"free":5,"pro":50},"beta":false}"#)
        .padding()
}
#endif
