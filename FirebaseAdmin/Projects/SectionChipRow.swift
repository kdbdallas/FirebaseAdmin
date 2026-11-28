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
                        Chip(section.label, systemImage: section.systemImage, isSelected: section == selection) {
                            selection = section
                        }
                        .id(section)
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
}

#if DEBUG
#Preview {
    @Previewable @State var section = ProjectSection.remoteConfig
    SectionChipRow(selection: $section)
}
#endif
