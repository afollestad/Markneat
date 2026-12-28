import Foundation
import MarkneatKit

/// Links opened from the open file (⌘-click, or a link's card): where each goes is `LinkTarget`'s call.
extension WorkspaceWindowModel {
    func openLink(_ destination: String) {
        switch LinkTarget(destination: destination, document: document?.session?.url) {
        case .web(let url):
            services.system.openExternally(url)
        case .file(let url):
            openLinkedFile(url)
        case .markdownFile(let url):
            services.router.open([url])
        case .confirm(let url) where url.isFileURL && editor.system.previewsFiles:
            openLinkedFile(url)
        case .confirm(let url):
            confirmation = .openLink(url)
        case .none:
            break
        }
    }

    /// The link a confirmation asked about, which the person chose to open.
    package func confirmOpenLink(_ url: URL) {
        if url.isFileURL {
            openLinkedFile(url)
        } else {
            services.system.openExternally(url)
        }
    }

    private func openLinkedFile(_ url: URL) {
        Task { [system = editor.system, window = hostWindow] in
            await system.openFile(url, in: window)
        }
    }
}
