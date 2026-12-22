import Foundation
import MarkneatKit
import Observation

/// The Settings window: which page shows and the pages visited before it, and the settings its controls change.
@MainActor
@Observable
package final class SettingsModel {
    package var page: SettingsPage {
        get { currentPage }
        set {
            guard newValue != currentPage else {
                return
            }
            backPages.append(currentPage)
            forwardPages.removeAll()
            currentPage = newValue
        }
    }

    package private(set) var backPages: [SettingsPage] = []
    package private(set) var forwardPages: [SettingsPage] = []
    @ObservationIgnored package let iCloud: ICloudSyncModel
    @ObservationIgnored package let notes: NotesLockService
    /// The families the Appearance page's font pickers offer.
    @ObservationIgnored package let fonts: InstalledFonts
    private var currentPage = SettingsPage.appearance
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let offeredCompanionApp: CompanionApp?
    @ObservationIgnored private let checksGrammar: Bool

    /// `iCloud` stands in for the app's iCloud sync, for a test.
    init(services: AppServices, iCloud: ICloudSyncModel? = nil) {
        store = services.settings
        self.iCloud = iCloud ?? services.iCloud
        notes = services.notes
        fonts = services.installedFonts
        offeredCompanionApp = services.companionApp
        checksGrammar = services.checksGrammar
    }

    package var settings: AppSettings {
        store.settings
    }

    /// The other platform's app, unless there's none to offer or this device hid its row.
    package var companionApp: CompanionApp? {
        store.settings.hidesCompanionApp ? nil : offeredCompanionApp
    }

    package func hideCompanionApp() {
        store.update { $0.hidesCompanionApp = true }
    }

    package func description(of page: SettingsPage) -> String {
        switch page {
        case .general: companionApp?.pageDescription ?? page.description
        case .editing: checksGrammar ? "Spelling and grammar checks as you type." : page.description
        case .appearance, .iCloud, .notesPassword, .updates: page.description
        }
    }

    package func update(_ transform: (inout AppSettings) -> Void) {
        store.update(transform)
    }

    /// The sidebar's sync glyph: Settings opens on iCloud.
    package func show(_ page: SettingsPage) {
        self.page = page
    }

    package func goBack() {
        guard let previous = backPages.popLast() else {
            return
        }
        forwardPages.append(currentPage)
        currentPage = previous
    }

    package func goForward() {
        guard let next = forwardPages.popLast() else {
            return
        }
        backPages.append(currentPage)
        currentPage = next
    }

    /// The last opening's history goes here rather than on close: an opener sets `page` before the window appears, and
    /// that write would count as a visit.
    package func windowOpened() {
        backPages.removeAll()
        forwardPages.removeAll()
    }
}

/// The Settings window's pages, in the order its side list and chip strip show them: alphabetical by title.
package enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance
    case editing
    case general
    case iCloud
    case notesPassword
    case updates

    package var id: Self { self }

    package var title: String {
        switch self {
        case .appearance: "Appearance"
        case .editing: "Editing"
        case .general: "General"
        case .iCloud: "iCloud"
        case .notesPassword: "Notes Password"
        case .updates: "Updates"
        }
    }

    package var systemImage: String {
        switch self {
        case .appearance: "paintbrush"
        case .editing: "pencil"
        case .general: "gearshape"
        case .iCloud: "icloud"
        case .notesPassword: "lock"
        case .updates: "arrow.down.circle"
        }
    }

    /// Read through `SettingsModel.description(of:)`, which fits it to the platform.
    var description: String {
        switch self {
        case .appearance: "How documents look: the theme, fonts, text size, spacing, and column width."
        case .editing: "Spelling checks as you type."
        // Without a companion app to offer, only the Mac has this page.
        case .general: "Which app opens Markdown files."
        case .iCloud: "Your iCloud workspaces and settings on every device you sign in to."
        case .notesPassword: "The password that opens your locked notes."
        case .updates: "New versions of Markneat, downloaded and verified before they install."
        }
    }
}
