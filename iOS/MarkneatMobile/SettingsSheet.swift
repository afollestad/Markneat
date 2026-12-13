import MarkneatUI
import SwiftUI

/// Settings, over the window: its pages listed, each opened in turn.
struct SettingsSheet: View {
    /// The Mac's General page (the default app) and Updates have nothing to offer on iOS, and iCloud waits for iOS to
    /// sync: its toggles would start sync without the push and foreground syncs that keep it current.
    static let pages: [SettingsPage] = [.appearance, .editing]

    let model: SettingsModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(Self.pages) { page in
                NavigationLink(value: page) {
                    Label(page.title, systemImage: page.systemImage)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsPageScreen(page: page, model: model)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct SettingsPageScreen: View {
    let page: SettingsPage
    let model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
                Text(page.description)
                    .foregroundStyle(.secondary)
                switch page {
                case .appearance:
                    AppearanceSettingsPage(model: model)
                case .editing:
                    EditingSettingsPage(model: model)
                case .general, .iCloud, .updates:
                    EmptyView()
                }
            }
            .padding(SettingsScreenLayout.settingsContentInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
