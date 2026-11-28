import SwiftUI

/// A capsule button used by the section picker, breakdown picker and crash filters.
struct Chip: View {
    let title: String
    let systemImage: String?
    /// A secondary figure after the title, such as a count.
    let detail: String?
    let isSelected: Bool
    let action: () -> Void

    init(_ title: String, systemImage: String? = nil, detail: String? = nil, isSelected: Bool,
         action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.detail = detail
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage).accessibilityHidden(true)
                }
                Text(title)
                if let detail {
                    Text(detail).monospacedDigit().opacity(0.7)
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            // A fill, not a background colour: the chip also has to show up inside a list row.
            .background(isSelected ? Color.accentColor : Color(.tertiarySystemFill), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
