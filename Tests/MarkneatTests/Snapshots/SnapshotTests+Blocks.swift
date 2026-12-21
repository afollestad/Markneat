import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Code, front matter, dividers, and HTML in the rendered view: highlighted code on its panel with a line too long to
/// wrap, front matter as its header (tag pills, then fields, a nested value dimmed), a divider's rule, and HTML shown as
/// what it renders to, centered.
extension SnapshotTests {
    static let blockDocument = """
    ---
    title: Release notes
    tags: [release, swift, mac]
    draft: false
    authors: {lead: Ana}
    subtitle:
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
        assertBothAppearances(BlockDocument(markdown: Self.blockDocument), size: CGSize(width: 620, height: 600))
    }

    /// The front matter's YAML shown in the header's place, as Edit YAML shows it.
    @Test
    @MainActor
    func revealedFrontMatter() {
        assertBothAppearances(BlockDocument(markdown: Self.blockDocument, revealsFrontMatter: true), size: CGSize(width: 620, height: 600))
    }

    /// The header's inputs for a new tag, after the pills, other notes' tags under them, and a new field's name and value,
    /// under the rows.
    @Test
    @MainActor
    func addingToFrontMatter() {
        assertBothAppearances(BlockDocument(markdown: Self.blockDocument, addsToFrontMatter: true), size: CGSize(width: 620, height: 420))
    }

    /// Insert ▸ Tags in a note with no front matter: the new tag's pill alone above the first block.
    @Test
    @MainActor
    func pendingTag() {
        let markdown = "Notes from the trip.\n\nA second paragraph.\n"
        assertBothAppearances(BlockDocument(markdown: markdown, opensTag: true), size: CGSize(width: 620, height: 220))
    }

    /// Front matter with fields but no tags: the tags' row holds only the Add Tag pill.
    @Test
    @MainActor
    func frontMatterWithoutTags() {
        let markdown = "---\ntitle: Trip\n---\n\nNotes from the trip.\n"
        assertBothAppearances(BlockDocument(markdown: markdown), size: CGSize(width: 620, height: 200))
    }

    /// Front matter with only tags: the pills, +, and the menu, with no Add Property row under them.
    @Test
    @MainActor
    func frontMatterWithOnlyTags() {
        let markdown = "---\ntags: [lisbon, food]\n---\n\nNotes from the trip.\n"
        assertBothAppearances(BlockDocument(markdown: markdown), size: CGSize(width: 620, height: 160))
    }

    /// Values too long for a line wrap in their inputs, and a `|` block shows its lines; each name stays beside its
    /// value's first line.
    @Test
    @MainActor
    func frontMatterOverManyLines() {
        let markdown = """
        ---
        title: A long weekend in Lisbon, from the tram up to the castle to the pastries in Belém
        notes: |
          Pack light.
          Book the tram early.
        city: Lisbon
        ---

        Notes from the trip.

        """
        assertBothAppearances(BlockDocument(markdown: markdown), size: CGSize(width: 520, height: 300))
    }

    /// Footnote markers, each its label raised and smaller in the accent, in a heading, a paragraph, italic and bold
    /// text, and a table's cell, no line taller for one; a label no note defines shows as typed. The notes show rendered
    /// in place, each hanging past its label's marker with a link back, one holding a list and one a marker of its own.
    static let footnoteDocument = """
    # Findings[^1]

    The survey ran twice.[^1] Its *second pass*[^note] found **more**[^2] than [^missing] suggested.

    | Site | Count |
    | --- | --- |
    | North[^note] | 12 |

    [^1]: The first note.
    [^2]: The second, with a list:

        - one
        - two

    [^note]: A named note, citing [^1].

    """

    @Test
    @MainActor
    func renderedFootnoteMarkers() {
        assertBothAppearances(BlockDocument(markdown: Self.footnoteDocument), size: CGSize(width: 520, height: 470))
    }

    /// The first notes' block showing its source to edit, as the caret going into it shows it, the other rendered.
    @Test
    @MainActor
    func revealedFootnote() {
        assertBothAppearances(BlockDocument(markdown: Self.footnoteDocument, revealsFirstNote: true), size: CGSize(width: 520, height: 470))
    }
}

private struct BlockDocument: NSViewRepresentable {
    let markdown: String
    var revealsFirstNote = false
    var revealsFrontMatter = false
    var addsToFrontMatter = false
    var opensTag = false

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        list.setDocument(document)
        if revealsFirstNote, let note = document.leaves.indices.first(where: { document.leaves[$0].kind == .raw(.footnoteDefinition) }) {
            list.engine.revealSource(ofLeaf: note)
        }
        if revealsFrontMatter {
            list.engine.revealSource(ofLeaf: 0)
        }
        if addsToFrontMatter {
            list.engine.beginAddingFrontMatterTag()
            list.engine.frontMatterHeader?.tagCatalog = ["travel", "portugal", "recipes"]
            list.engine.beginAddingFrontMatterField()
        }
        if opensTag {
            list.engine.insertBlock(.tags)
        }
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
