import MarkneatAppCore
import MarkneatUI
import SwiftUI

/// Settings, over the window: its pages listed, each opened in turn.
struct SettingsSheet: View {
    /// The Mac's default app and Updates have nothing to offer on iOS, so General shows only for the companion app.
    static func pages(showingGeneral: Bool) -> [SettingsPage] {
        showingGeneral ? [.appearance, .editing, .general, .iCloud, .notesPassword] : [.appearance, .editing, .iCloud, .notesPassword]
    }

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
            List(Self.pages(showingGeneral: model.companionApp != nil)) { page in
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
        .onChange(of: model.companionApp == nil) { _, isHidden in
            if isHidden {
                path.removeAll { $0 == .general }
            }
        }
    }
}

extension FocusedValues {
    @Entry var settingsPresenter: SettingsPresenter?
}

/// A window's Settings sheet: a class, since a closure in `FocusedValues` would rebuild the menus on every update.
@MainActor
@Observable
final class SettingsPresenter {
    var isShown = false
    private(set) var page: SettingsPage?

    func open(_ page: SettingsPage? = nil) {
        self.page = page
        isShown = true
    }
}

struct SettingsPageScreen: View {
    let page: SettingsPage
    let model: SettingsModel
    /// Kept from when the page opened: hiding General's companion app pops the page, which would otherwise describe the
    /// Mac's General on its way out.
    @State private var description: String

    init(page: SettingsPage, model: SettingsModel) {
        self.page = page
        self.model = model
        _description = State(initialValue: model.description(of: page))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
                Text(description)
                    .foregroundStyle(.secondary)
                switch page {
                case .appearance:
                    AppearanceSettingsPage(model: model)
                case .editing:
                    EditingSettingsPage(model: model)
                case .iCloud:
                    ICloudSettingsPage(model: model.iCloud)
                case .notesPassword:
                    NotesPasswordSettingsPage(notes: model.notes)
                case .general:
                    CompanionAppSection(model: model)
                case .updates:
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
