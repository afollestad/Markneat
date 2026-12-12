import Foundation

/// Asks once, on this Mac, whether Markneat should be the default Markdown app. Info.plist only ranks Markneat as an
/// alternate, so installing it never takes `.md` files from another app without asking.
@MainActor
enum DefaultAppPrompt {
    static let askedKey = "askedToBeDefaultMarkdownApp"

    static func runIfNeeded(mac: MacServices) async {
        let preferences = mac.services.profile.preferences
        guard !preferences.bool(forKey: askedKey) else {
            return
        }
        preferences.set(true, forKey: askedKey)
        guard !mac.system.isDefaultMarkdownApp, mac.system.askToBecomeDefaultMarkdownApp() else {
            return
        }
        await makeDefault(mac)
    }

    /// Markneat ▸ Make Markneat the Default Markdown App…: asks, as the first launch did, and makes it so on a yes; or
    /// says it already is, rather than offering what's done.
    static func ask(mac: MacServices) async {
        guard !mac.system.isDefaultMarkdownApp else {
            mac.system.showAlreadyDefaultMarkdownApp()
            return
        }
        guard mac.system.askToBecomeDefaultMarkdownApp() else {
            return
        }
        await makeDefault(mac)
    }

    /// Makes it so, or says why it couldn't be: after a yes, silence would read as success.
    private static func makeDefault(_ mac: MacServices) async {
        do {
            try await mac.system.makeDefaultMarkdownApp()
        } catch {
            mac.system.showDefaultMarkdownAppFailure(reason: error.localizedDescription)
        }
    }
}
