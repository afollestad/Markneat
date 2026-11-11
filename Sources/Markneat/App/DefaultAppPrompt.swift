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
        try? await services.system.makeDefaultMarkdownApp()
    }
}
