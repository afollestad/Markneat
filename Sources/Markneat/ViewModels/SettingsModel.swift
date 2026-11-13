import Foundation
import MarkneatKit
import Observation

/// The Settings window: which page shows, the settings its controls change, and what the General page asks of macOS
/// (whether Markneat opens Markdown files, and making it).
@MainActor
@Observable
final class SettingsModel {
    var page = SettingsPage.appearance
    private(set) var isDefaultMarkdownApp: Bool
    /// While macOS is making Markneat the default, so Make Default can't ask twice.
    private(set) var isMakingDefault = false
    /// Why making Markneat the default app last failed.
    private(set) var defaultAppError: String?
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let system: any AppSystem

    init(services: AppServices) {
        store = services.settings
        system = services.system
        isDefaultMarkdownApp = services.system.isDefaultMarkdownApp
    }

    var settings: AppSettings {
        store.settings
    }

    func update(_ transform: (inout AppSettings) -> Void) {
        store.update(transform)
    }

    /// Asks macOS again (`SettingsScreen` calls it whenever the window becomes key): another app, or Markneat ▸ Make
    /// Markneat the Default Markdown App…, may have changed which app opens Markdown files since.
    func refreshDefaultApp() {
        isDefaultMarkdownApp = system.isDefaultMarkdownApp
    }

    func makeDefaultMarkdownApp() async {
        guard !isMakingDefault else {
            return
        }
        isMakingDefault = true
        defer { isMakingDefault = false }
        do {
            try await system.makeDefaultMarkdownApp()
            defaultAppError = nil
        } catch {
            defaultAppError = error.localizedDescription
        }
        refreshDefaultApp()
    }
}

/// The Settings window's pages, in the order its side list and chip strip show them: alphabetical by title.
enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance
    case editing
    case general

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .editing: "Editing"
        case .general: "General"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: "paintbrush"
        case .editing: "pencil"
        case .general: "gearshape"
        }
    }

    var description: String {
        switch self {
        case .appearance: "How documents look: the theme, fonts, text size, spacing, and column width."
        case .editing: "Spelling and grammar checks as you type."
        case .general: "Which app opens Markdown files."
        }
    }
}
