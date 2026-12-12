import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// A short note in the rendered view, drawn with the settings being chosen: what the Appearance page changes, live.
struct AppearancePreview: NSViewRepresentable {
    static let markdown = """
    # Weekend in Lisbon

    Take the **tram** up to the castle early, before the *queues*, and keep `tickets.pdf` handy.

    - Pastéis by the monastery
    - Sunset from the miradouro

    > Saudade: a longing for what's far away.

    """

    let settings: AppSettings
    /// `InstalledFonts.generation`: a family installed or removed resolves anew.
    let fontsGeneration: Int
    @Environment(\.appAccent) private var accent

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(settings, accent: accent))
        list.setDocument(MarkdownParser.parse(SourceBuffer(Self.markdown)))
        return list
    }

    func updateNSView(_ list: BlockListView, context: Context) {
        list.setTheme(EditorTheme(settings, accent: accent))
    }
}
