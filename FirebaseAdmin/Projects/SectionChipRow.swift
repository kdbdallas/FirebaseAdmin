import SwiftUI

/// A horizontally scrolling row of section chips. The selected chip is scrolled into view on
/// appear (a restored section) and whenever the selection changes.
struct SectionChipRow: View {
    @Binding var selection: ProjectSection

    init(selection: Binding<ProjectSection>) {
        _selection = selection
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ProjectSection.allCases) { section in
                        chip(section).id(section)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, new in
                withAnimation { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private func chip(_ section: ProjectSection) -> some View {
        let isSelected = section == selection
        return Button {
            selection = section
        } label: {
            Label(section.label, systemImage: section.systemImage)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(isSelected ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.background.secondary), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#if DEBUG
#Preview {
    @Previewable @State var section = ProjectSection.remoteConfig
    SectionChipRow(selection: $section)
}
#endif
