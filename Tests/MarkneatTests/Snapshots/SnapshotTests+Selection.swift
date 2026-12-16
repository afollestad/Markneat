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

    /// Selections across where a block too long to show whole goes from one segment to the next: code's lines, and a
    /// paragraph's words.
    @Test
    @MainActor
    func renderedSelectionsAcrossSegments() throws {
        let code = "```\n" + (0..<2_000).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```\n"
        let paragraph = (0..<60_000).map { "w\($0)" }.joined(separator: " ") + "\n"
        func across(_ markdown: String) throws -> SelectedDocument {
            let document = MarkdownParser.parse(SourceBuffer(markdown))
            let segments = try #require(BlockRenderer.segmentedText(of: document.leaves[0], in: document))
            let edge = segments.utf16Offset(ofSegment: 1)
            let selection = DocumentSelection(
                anchor: DocumentPosition(index: 0, offset: edge - 40),
                focus: DocumentPosition(index: 0, offset: edge + 9)
            )
            return SelectedDocument(
                markdown: markdown,
                selection: selection,
                place: BlockListPlace(leaf: 0, segment: 1, offset: -90, wasWhole: false)
            )
        }
        let top = try across(code), bottom = try across(paragraph)
        assertBothAppearances(
            VStack(spacing: 0) {
                top.frame(height: 200)
                Divider()
                bottom.frame(height: 200)
            },
            size: CGSize(width: 620, height: 401)
        )
    }
}

/// A rendered document with something selected, as the list draws it once it's tiled.
private struct SelectedDocument: NSViewRepresentable {
    let markdown: String
    var selection: DocumentSelection?
    var blocks: BlockSelection?
    var matches: [NSRange] = []
    /// Where it's scrolled to, once it's shown.
    var place: BlockListPlace?

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.scrollerStyle = .overlay
        list.isEditable = true
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        if let place {
            list.engine.scroll(to: place)
        }
        list.engine.selection = selection
        list.engine.blockSelection = blocks
        list.findMatches = matches
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
