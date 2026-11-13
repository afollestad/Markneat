import MarkneatKit
import SwiftUI

/// The Settings window (⌘,, or the toolbar's gear): one for the app, whatever workspace window is in front.
struct SettingsWindow: View {
    static let id = "settings"

    @State private var model: SettingsModel

    init(services: AppServices) {
        _model = State(initialValue: SettingsModel(services: services))
    }

    var body: some View {
        SettingsScreen(model: model)
            .frame(minWidth: 420, minHeight: 360)
    }
}

/// The trailing toolbar gear, which opens Settings.
struct SettingsToolbarButton: ToolbarContent {
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                openWindow(id: SettingsWindow.id)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings")
        }
    }
}
