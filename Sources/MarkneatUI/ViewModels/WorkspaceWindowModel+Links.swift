import Foundation
import MarkneatKit

/// Links opened from the open file (⌘-click, or a link's card): where each goes is `LinkTarget`'s call.
extension WorkspaceWindowModel {
    func openLink(_ destination: String) {
        switch LinkTarget(destination: destination, document: document?.session?.url) {
        case .web(let url), .file(let url):
            services.system.openExternally(url)
        case .markdownFile(let url):
            services.router.open([url])
        case .confirm(let url):
            confirmation = .openLink(url)
        case .none:
            break
        }
    }

    /// The link a confirmation asked about, which the person chose to open.
    package func confirmOpenLink(_ url: URL) {
        services.system.openExternally(url)
    }
}
