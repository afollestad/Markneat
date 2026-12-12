import Foundation
import MarkneatKit
import Observation

/// The Settings window: which page shows and the pages visited before it, and the settings its controls change.
@MainActor
@Observable
final class SettingsModel {
    var page: SettingsPage {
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

    private(set) var backPages: [SettingsPage] = []
    private(set) var forwardPages: [SettingsPage] = []
    @ObservationIgnored let iCloud: ICloudSyncModel
    /// The families the Appearance page's font pickers offer.
    @ObservationIgnored let fonts: InstalledFonts
    private var currentPage = SettingsPage.appearance
    @ObservationIgnored private let store: SettingsStore

    /// `iCloud` stands in for the app's iCloud sync, for a test.
    init(services: AppServices, iCloud: ICloudSyncModel? = nil) {
        store = services.settings
        self.iCloud = iCloud ?? services.iCloud
        fonts = services.installedFonts
    }

    var settings: AppSettings {
        store.settings
    }

    func update(_ transform: (inout AppSettings) -> Void) {
        store.update(transform)
    }

    /// The sidebar's sync glyph: Settings opens on iCloud.
    func show(_ page: SettingsPage) {
        self.page = page
    }

    func goBack() {
        guard let previous = backPages.popLast() else {
            return
        }
        forwardPages.append(currentPage)
        currentPage = previous
    }

    func goForward() {
        guard let next = forwardPages.popLast() else {
            return
        }
        backPages.append(currentPage)
        currentPage = next
    }

    /// The last opening's history goes here rather than on close: an opener sets `page` before the window appears, and
    /// that write would count as a visit.
    func windowOpened() {
        backPages.removeAll()
        forwardPages.removeAll()
    }
}

/// The Settings window's pages, in the order its side list and chip strip show them: alphabetical by title.
enum SettingsPage: String, CaseIterable, Identifiable {
    case appearance
    case editing
    case general
    case iCloud
    case updates

    var id: Self { self }

    var title: String {
        switch self {
        case .appearance: "Appearance"
        case .editing: "Editing"
        case .general: "General"
        case .iCloud: "iCloud"
        case .updates: "Updates"
        }
    }

    var systemImage: String {
        switch self {
        case .appearance: "paintbrush"
        case .editing: "pencil"
        case .general: "gearshape"
        case .iCloud: "icloud"
        case .updates: "arrow.down.circle"
        }
    }

    var description: String {
        switch self {
        case .appearance: "How documents look: the theme, fonts, text size, spacing, and column width."
        case .editing: "Spelling and grammar checks as you type."
        case .general: "Which app opens Markdown files."
        case .iCloud: "Your iCloud workspaces and settings on every device you sign in to."
        case .updates: "New versions of Markneat, downloaded and verified before they install."
        }
    }
}
