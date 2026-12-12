import MarkneatEditorCore
import MarkneatKit
import MarkneatUI

/// Lays nothing out: iOS prints and saves PDFs only once its editor can mount a page's blocks, which `PageRenderer`
/// draws from.
struct MobilePrinter: DocumentPrinter {
    func layout(
        _ document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL,
        allowsRemoteImages: Bool
    ) -> any PrintLayout {
        EmptyLayout()
    }
}

private final class EmptyLayout: PrintLayout {
    func prepare(progress: (Double) -> Void) async throws {}

    func run(savingPDFTo pdf: URL?, in window: PlatformWindow?) async -> Bool {
        false
    }
}
