import SwiftUI

/// Chooses which of the project's apps (iOS or Android) a section shows.
struct AppPicker: View {
    let apps: [ProjectApp]
    @Binding var selection: String?

    var body: some View {
        Menu {
            Picker("App", selection: $selection) {
                ForEach(apps) { app in
                    Label {
                        Text(app.displayName)
                        Text("\(app.platform.label) · \(app.identifier)")
                    } icon: {
                        Image(systemName: app.platform.systemImage)
                    }
                    .tag(Optional(app.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            // An HStack rather than a Label: toolbars render Labels icon-only.
            HStack(spacing: 4) {
                Image(systemName: selectedApp?.platform.systemImage ?? "app")
                Text(selectedApp?.displayName ?? "App").lineLimit(1)
            }
        }
        .fixedSize()
        .accessibilityLabel("App")
        .accessibilityValue(selectedApp.map { "\($0.displayName), \($0.platform.label)" } ?? "None")
    }

    private var selectedApp: ProjectApp? { apps.first { $0.id == selection } }
}

extension AppPlatform {
    var label: String {
        switch self {
        case .ios: "iOS"
        case .android: "Android"
        }
    }

    var systemImage: String {
        switch self {
        case .ios: "apple.logo"
        case .android: "smartphone"
        }
    }
}
