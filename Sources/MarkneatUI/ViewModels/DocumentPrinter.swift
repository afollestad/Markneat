import MarkneatEditorCore
import MarkneatKit

/// Lays documents out for paper, and prints them or saves them as PDFs, in each app's own way (`EditorServices.printer`).
@MainActor
package protocol DocumentPrinter {
    func layout(
        _ document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL,
        allowsRemoteImages: Bool
    ) -> any PrintLayout
}

/// One document laid out for paper.
@MainActor
package protocol PrintLayout: AnyObject {
    /// Lays out every page, telling `progress` the share done; throws once cancelled.
    func prepare(progress: (Double) -> Void) async throws
    /// Prints the pages, or saves them as a PDF at `pdf`, as a sheet on `window`; `false` when that didn't finish.
    func run(savingPDFTo pdf: URL?, in window: PlatformWindow?) async -> Bool
}
