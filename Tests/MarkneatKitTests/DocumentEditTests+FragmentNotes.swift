import Foundation
import Testing

@testable import MarkneatKit

/// A copy finds, on asking, the notes its markers name and it didn't copy (`DocumentFragment.footnoteSources()`), for its
/// rich text to write.
extension DocumentEditTests {
    /// A copy of the first block's text.
    private func copy(_ markdown: String) -> DocumentFragment {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let end = DocumentPosition(index: 0, offset: document.content(at: 0).length)
        return document.fragment(from: DocumentPosition(index: 0, offset: 0), to: end)
    }

    @Test
    func aCopiedMarkerBringsItsNote() {
        #expect(copy("A claim[^1].\n\n[^1]: The note.\n").footnoteSources() == ["^1": "[^1]: The note."])
        #expect(copy("A claim[^Note].\n\n  [^note]:  The note.\n").footnoteSources() == ["^note": "[^note]:  The note."])
        // Its first definition, as for links; and a note's own blocks, past its item's prefix.
        #expect(copy("A[^1].\n\n[^1]: First.\n\n[^1]: Second.\n").footnoteSources() == ["^1": "[^1]: First."])
        #expect(copy("- A[^n].\n- [^n]: First.\n\n      More.\n").footnoteSources() == ["^n": "[^n]: First.\n\n    More."])
        #expect(copy("| A[^1] |\n| - |\n\n[^1]: In a row.\n").footnoteSources() == ["^1": "[^1]: In a row."])
    }

    @Test
    func aCopiedMarkerBringsTheNotesItsNoteNames() {
        let markdown = "A[^1].\n\n[^1]: See [^2].\n\n[^2]: Two, see [^1].\n\n[^3]: Unused.\n"
        #expect(copy(markdown).footnoteSources() == ["^1": "[^1]: See [^2].", "^2": "[^2]: Two, see [^1]."])
    }

    @Test
    func aCopyBringsNoNoteItHoldsOrNoMarkerNames() {
        let document = MarkdownParser.parse(SourceBuffer("A[^1] [^x].\n\n[^1]: See [^2].\n\n[^2]: Two.\n\n[^3]: Unused.\n"))
        #expect(document.fragment(blocks: 0..<4).footnoteSources().isEmpty)
        #expect(document.fragment(blocks: 0..<2).footnoteSources() == ["^2": "[^2]: Two."])
        #expect(document.fragment(blocks: 1..<2).footnoteSources() == ["^2": "[^2]: Two."])
        #expect(copy("Text [^x] and `[^1]`.\n\n[^1]: Note.\n").footnoteSources().isEmpty)
        #expect(copy("No notes [^1].\n").footnoteSources().isEmpty)
    }

    /// A copy starting partway into a note holds its text, which reads as a paragraph once pasted: the notes that text
    /// names come too.
    @Test
    func aCopyStartingInsideANoteBringsWhatItsTextNames() {
        let document = MarkdownParser.parse(SourceBuffer("Text[^1][^2].\n\n[^1]: See [^3].\n\n[^2]: Two.\n\n[^3]: Three.\n"))
        let copied = document.fragment(from: DocumentPosition(index: 1, offset: 6), to: DocumentPosition(index: 2, offset: 10))
        #expect(copied.footnoteSources() == ["^3": "[^3]: Three."])
    }

    /// The notes a copy's markers name, and the notes its notes name in turn, that the document defines but the copy
    /// neither holds nor brings (`DocumentFragment.footnoteSources()`); and the keys of brought notes the copy holds, or
    /// whose source defines another.
    static func missingNotes(of fragment: DocumentFragment, from document: MarkdownDocument) -> Set<String> {
        var held: Set<String> = []
        var named: Set<String> = []
        for index in fragment.document.leaves.indices {
            let content = fragment.document.content(at: index)
            named.formUnion(content.footnoteKeys)
            let labels = fragment.document.footnoteLabels(of: fragment.document.leaves[index])
            held.formUnion(labels.map { ReferenceTable.footnoteKey(for: String(utf8: $0)) })
            if !labels.isEmpty || fragment.document.leaves[index].kind == .raw(.footnoteDefinition) {
                named.formUnion(MarkdownDocument.footnoteKeys(namedIn: content.asText[...]))
            }
        }
        let brought = fragment.footnoteSources()
        var misfiled: Set<String> = []
        for (key, source) in brought {
            if FootnoteReader.labels(in: Array(source.utf8)[...]).first.map({ ReferenceTable.footnoteKey(for: String(utf8: $0)) }) != key {
                misfiled.insert(key)
            }
            named.formUnion(MarkdownDocument.footnoteKeys(namedIn: source[...]))
        }
        let missing = named.intersection(document.references.footnotes).subtracting(held).subtracting(brought.keys)
        return missing.union(misfiled).union(held.intersection(brought.keys))
    }
}
