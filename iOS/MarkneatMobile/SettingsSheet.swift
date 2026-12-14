import MarkneatUI
import SwiftUI

/// Settings, over the window: its pages listed, each opened in turn.
struct SettingsSheet: View {
    /// The Mac's General page (the default app) and Updates have nothing to offer on iOS.
    static let pages: [SettingsPage] = [.appearance, .editing, .iCloud]

    let model: SettingsModel
    @State private var path: [SettingsPage]
    @Environment(\.dismiss) private var dismiss

    /// Settings, already turned to `page`.
    init(model: SettingsModel, opening page: SettingsPage? = nil) {
        self.model = model
        _path = State(initialValue: page.map { [$0] } ?? [])
    }

    var body: some View {
        NavigationStack(path: $path) {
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
                case .iCloud:
                    ICloudSettingsPage(model: model.iCloud)
                case .general, .updates:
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
