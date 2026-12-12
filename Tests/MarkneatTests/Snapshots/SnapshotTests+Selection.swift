import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The rendered view's selections: one across blocks, through the gaps between them, with find's matches outlined; and
/// whole blocks selected.
extension SnapshotTests {
    static let selectionDocument = """
    # Trip plans

    Pack the **tent** and the stove, then check the weather for the coast.

    - Maps for the trail
    - Water filter

    Leave early to beat the traffic on the coast road.

    """

    @Test
    @MainActor
    func renderedSelections() {
        let text = DocumentSelection(anchor: DocumentPosition(index: 1, offset: 9), focus: DocumentPosition(index: 3, offset: 5))
        // Each "coast", in find's offsets.
        let matches = [NSRange(location: 71, length: 5), NSRange(location: 149, length: 5)]
        assertBothAppearances(
            VStack(spacing: 0) {
                SelectedDocument(markdown: Self.selectionDocument, selection: text, matches: matches)
                Divider()
                SelectedDocument(markdown: Self.selectionDocument, blocks: BlockSelection(anchor: 2, focus: 3))
            },
            size: CGSize(width: 620, height: 520)
        )
    }
}

/// A rendered document with something selected, as the list draws it once it's tiled.
private struct SelectedDocument: NSViewRepresentable {
    let markdown: String
    var selection: DocumentSelection?
    var blocks: BlockSelection?
    var matches: [NSRange] = []

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        list.engine.selection = selection
        list.engine.blockSelection = blocks
        list.findMatches = matches
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
