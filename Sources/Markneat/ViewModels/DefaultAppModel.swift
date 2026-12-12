import MarkneatKit
import Observation

/// Settings ▸ General: whether Markneat opens Markdown files, and making it.
@MainActor
@Observable
final class DefaultAppModel {
    private(set) var isDefaultMarkdownApp: Bool
    /// While macOS is making Markneat the default, so Make Default can't ask twice.
    private(set) var isMakingDefault = false
    /// Why making Markneat the default app last failed.
    private(set) var defaultAppError: String?
    @ObservationIgnored private let system: any MacSystem

    init(system: any MacSystem) {
        self.system = system
        isDefaultMarkdownApp = system.isDefaultMarkdownApp
    }

    /// Asks macOS again (whenever the Settings window becomes key): another app, or Markneat ▸ Make Markneat the
    /// Default Markdown App…, may have changed which app opens Markdown files since.
    func refresh() {
        isDefaultMarkdownApp = system.isDefaultMarkdownApp
    }

    /// The Settings window closed: one model serves every opening, so a Make Default failure doesn't greet the next.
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
        refresh()
    }
}
