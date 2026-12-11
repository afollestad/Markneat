import Foundation
import MarkneatKit
import Observation

/// The Settings window: which page shows and the pages visited before it, the settings its controls change, what the
/// General page asks of macOS (whether Markneat opens Markdown files, and making it), and the Updates page's updater.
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
    @ObservationIgnored let updates: UpdatesModel
    @ObservationIgnored let iCloud: ICloudSyncModel
    /// The families the Appearance page's font pickers offer.
    @ObservationIgnored let fonts: InstalledFonts
    private(set) var isDefaultMarkdownApp: Bool
    /// While macOS is making Markneat the default, so Make Default can't ask twice.
    private(set) var isMakingDefault = false
    /// Why making Markneat the default app last failed.
    private(set) var defaultAppError: String?
    private var currentPage = SettingsPage.appearance
    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let system: any AppSystem

    /// `iCloud` stands in for the app's iCloud sync, for a test.
    init(services: AppServices, iCloud: ICloudSyncModel? = nil) {
        store = services.settings
        system = services.system
        updates = services.updates
        self.iCloud = iCloud ?? services.iCloud
        fonts = services.installedFonts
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

    func setChecksForUpdatesAutomatically(_ isOn: Bool) {
        update { $0.checksForUpdatesAutomatically = isOn }
        updates.checksAutomaticallyChanged(to: isOn)
    }

    /// For the toolbar's gear: while it shows a badge, it opens Updates; otherwise Settings opens where it was.
    func openFromToolbar() {
        if updates.manager.badgeState != .none {
            page = .updates
        }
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

    /// Markneat ▸ Check for Updates…: Updates, checking.
    func checkForUpdates() {
        page = .updates
        Task { await updates.check() }
    }

    /// The last opening's history goes here rather than on close: an opener sets `page` before the window appears, and
    /// that write would count as a visit.
    func windowOpened() {
        backPages.removeAll()
        forwardPages.removeAll()
    }

    /// The window closed: one model serves every opening, so a Make Default failure doesn't greet the next.
    func windowClosed() {
        defaultAppError = nil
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
