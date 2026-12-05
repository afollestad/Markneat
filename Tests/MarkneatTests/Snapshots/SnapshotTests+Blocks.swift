import AppKit
import MarkneatKit
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor

/// Code, front matter, dividers, and HTML in the rendered view: highlighted code on its panel with a line too long to
/// wrap, YAML front matter, a divider's rule, and HTML shown as what it renders to, centered.
extension SnapshotTests {
    static let blockDocument = """
    ---
    title: Release notes
    draft: false
    ---

    <h2 align="center">Markneat <em>1.0</em></h2>
    <p align="center">A Markdown editor for the <b>Mac</b>.</p>

    ```swift
    // Greets everyone, however long the list of names grows past the edge of the block.
    @MainActor func greet(_ names: [String]) {
        for name in names where !name.isEmpty {
            print("Hello, \\(name)! You're number \\(names.count) of 42 in a list that runs on and on.")
        }
    }
    ```

    ---

    <details><summary>Tags the view doesn't render</summary>show their source.</details>

    """

    @Test
    @MainActor
    func renderedBlocks() {
        assertBothAppearances(BlockDocument(markdown: Self.blockDocument), size: CGSize(width: 620, height: 520))
    }

    /// Footnote markers, each its label raised and smaller in the accent, in a heading, a paragraph, italic and bold
    /// text, and a table's cell, no line taller for one; a label no note defines shows as typed.
    static let footnoteDocument = """
    # Findings[^1]

    The survey ran twice.[^1] Its *second pass*[^note] found **more**[^2] than [^missing] suggested.

    | Site | Count |
    | --- | --- |
    | North[^note] | 12 |

    [^1]: The first note.
    [^2]: The second.
    [^note]: A named note.

    """

    @Test
    @MainActor
    func renderedFootnoteMarkers() {
        assertBothAppearances(BlockDocument(markdown: Self.footnoteDocument), size: CGSize(width: 520, height: 330))
    }
}

private struct BlockDocument: NSViewRepresentable {
    let markdown: String

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
