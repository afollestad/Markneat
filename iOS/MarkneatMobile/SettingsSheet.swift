import MarkneatAppCore
import MarkneatUI
import SwiftUI

/// Settings, over the window: its pages listed, each opened in turn.
struct SettingsSheet: View {
    /// General and Updates have nothing to offer on iOS.
    private static let pages: [SettingsPage] = [.appearance, .editing, .iCloud, .notesPassword]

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
            List {
                Section {
                    ForEach(Self.pages) { page in
                        NavigationLink(value: page) {
                            Label(page.title, systemImage: page.systemImage)
                        }
                    }
                }
                Section {
                    PrivacyPolicyLink()
                    NavigationLink {
                        LicensesScreen()
                    } label: {
                        Label("Licenses", systemImage: "doc.text")
                    }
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

struct PrivacyPolicyLink: View {
    var body: some View {
        if let url = MenuCommand.privacyPolicy.url {
            Link(destination: url) {
                Label(MenuCommand.privacyPolicy.title, systemImage: "hand.raised")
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
                Text(model.description(of: page))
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
