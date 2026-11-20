import Foundation

/// Asks once, on this Mac, whether Markneat should be the default Markdown app. Info.plist only ranks Markneat as an
/// alternate, so installing it never takes `.md` files from another app without asking.
@MainActor
enum DefaultAppPrompt {
    static let askedKey = "askedToBeDefaultMarkdownApp"

    static func runIfNeeded(services: AppServices) async {
        let preferences = services.profile.preferences
        guard !preferences.bool(forKey: askedKey) else {
            return
        }
        preferences.set(true, forKey: askedKey)
        guard !services.system.isDefaultMarkdownApp, services.system.askToBecomeDefaultMarkdownApp() else {
            return
        }
        await makeDefault(services)
    }

    /// Markneat ▸ Make Markneat the Default Markdown App…: asks, as the first launch did, and makes it so on a yes; or
    /// says it already is, rather than offering what's done.
    static func ask(services: AppServices) async {
        guard !services.system.isDefaultMarkdownApp else {
            services.system.showAlreadyDefaultMarkdownApp()
            return
        }
        guard services.system.askToBecomeDefaultMarkdownApp() else {
            return
        }
        await makeDefault(services)
    }

    /// Makes it so, or says why it couldn't be: after a yes, silence would read as success.
    private static func makeDefault(_ services: AppServices) async {
        do {
            try await services.system.makeDefaultMarkdownApp()
        } catch {
            services.system.showDefaultMarkdownAppFailure(reason: error.localizedDescription)
        }
    }
}
