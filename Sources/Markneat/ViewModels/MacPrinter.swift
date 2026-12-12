import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI

/// Prints through AppKit's print operations on the paper Page Setup chose.
@MainActor
struct MacPrinter: DocumentPrinter {
    let system: any MacSystem

    func layout(
        _ document: MarkdownDocument,
        title: String,
        theme: EditorTheme,
        imageDirectory: URL,
        allowsRemoteImages: Bool
    ) -> any PrintLayout {
        let view = DocumentPrintView(
            document: document,
            title: title,
            theme: theme,
            imageDirectory: imageDirectory,
            allowsRemoteImages: allowsRemoteImages,
            printInfo: NSPrintInfo.shared
        )
        return MacPrintLayout(view: view, system: system)
    }

    /// File ▸ Page Setup…, as a sheet on `window`.
    func pageSetup(in window: NSWindow?) async {
        await system.runPageSetup(NSPrintInfo.shared, in: window)
    }
}

@MainActor
private final class MacPrintLayout: PrintLayout {
    private let view: DocumentPrintView
    private let system: any MacSystem

    init(view: DocumentPrintView, system: any MacSystem) {
        self.view = view
        self.system = system
    }

    func prepare(progress: (Double) -> Void) async throws {
        try await view.prepare(progress: progress)
    }

    func run(savingPDFTo pdf: URL?, in window: NSWindow?) async -> Bool {
        await system.run(view.operation(savingPDFTo: pdf), in: window)
    }
}
