import Foundation
import Testing

@testable import MarkneatKit

/// Find's Replace renaming a definition's label: the references find can't reach follow it.
extension DocumentEditTests {
    /// `old` replaced with `new` wherever find reads it (each leaf's display text), as Replace All makes it, or only in
    /// leaf `only`.
    private func replaceFound(_ old: String, with new: String, in document: inout MarkdownDocument, only: Int? = nil) -> [Int] {
        var byLeaf: [(leaf: Int, edits: [(range: Range<Int>, string: String)])] = []
        for index in (0..<document.leaves.count).reversed() where only == nil || only == index {
            let text = document.displayText(at: index) as NSString
            var edits: [(range: Range<Int>, string: String)] = []
            var search = NSRange(location: 0, length: text.length)
            while case let found = text.range(of: old, range: search), found.location != NSNotFound {
                edits.insert((found.location..<NSMaxRange(found), new), at: 0)
                search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
            }
            if !edits.isEmpty {
                byLeaf.append((index, edits))
            }
        }
        return document.replaceFoundText(byLeaf)
    }

    @Test
    func replaceAllRenamingANoteRelabelsItsMarkers() {
        let source = "Text[^note].\n\nA note[^note].\n\n| a |\n| --- |\n| x[^note] |\n\n[^note]: A remark.\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        let relabelled = replaceFound("note", with: "memo", in: &document)
        #expect(Set(relabelled) == [0, 1, 4])
        #expect(document.references.footnotes == ["^memo"])
        #expect(markerLabels(document.content(at: 0)) == ["memo"])
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Text[^memo].\n\nA memo[^memo].\n\n| a |\n| --- |\n| x[^memo] |\n\n[^memo]: A remark.\n")
        expectReadsAsSaved(document)
    }

    /// Replace in the definition alone relabels `[^note]` in another note's text too, which find shows as text.
    @Test
    func replaceRenamingANoteRelabelsOtherNotesNamingIt() {
        var document = MarkdownParser.parse(SourceBuffer("See[^note][^b].\n\n[^note]: A.\n\n[^b]: Also [^note].\n"))
        _ = replaceFound("note", with: "memo", in: &document, only: 1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "See[^memo][^b].\n\n[^memo]: A.\n\n[^b]: Also [^memo].\n")
        expectReadsAsSaved(document)
    }

    @Test
    func replaceRenamingANoteRelabelsAParagraphLongEnoughToShowInSegments() {
        let words = Array(repeating: "word", count: MarkdownParser.largeParagraphBytes / 5 + 1).joined(separator: " ")
        var document = MarkdownParser.parse(SourceBuffer("See[^note] " + words + "\n\n[^note]: A remark.\n"))
        let relabelled = replaceFound("note", with: "memo", in: &document, only: 1)
        #expect(relabelled == [0])
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "See[^memo] " + words + "\n\n[^memo]: A remark.\n")
        expectReadsAsSaved(document)
    }

    @Test
    func replaceRenamingALinksDefinitionRelabelsItsLinksAndImages() {
        let source = "See [t][ref], [ref], ![a][ref], ![ref][] and ![ref] .\n\n[ref]: /u.png\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        let relabelled = replaceFound("ref", with: "memo", in: &document, only: 1)
        #expect(relabelled == [0])
        #expect(document.references.definition(for: "memo")?.destination == "/u.png")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes)
            == "See [t][memo], [ref][memo], ![a][memo], ![ref][memo] and ![ref][memo] .\n\n[memo]: /u.png\n")
        expectReadsAsSaved(document)
    }

    /// Swift takes each bracket and the mark beside it, at the text's start or its end, as one `Character`.
    @Test(arguments: ["\u{200C}t", "t\u{6DD}"])
    func replaceRelabelsLinksAndImagesWhoseTextJoinsItsBrackets(text: String) {
        var document = MarkdownParser.parse(SourceBuffer("See [\(text)][ref] and ![\(text)][ref].\n\n[ref]: /u.png\n"))
        #expect(replaceFound("ref", with: "memo", in: &document, only: 1) == [0])
        let saved = "See [\(text)][memo] and ![\(text)][memo].\n\n[memo]: /u.png\n"
        #expect(MarkdownSerializer.serialize(document).bytes.elementsEqual(saved.utf8))
        expectReadsAsSaved(document)
    }

    /// A rename merging into a label already defined, one another definition still defines the old label, or an edit
    /// leaving the definition unlabelled: the markers are left to show as text, as the file reads them.
    @Test(arguments: [
        ("See[^note][^memo].\n\n[^note]: A.\n\n[^memo]: B.\n", 1, "note", "memo"),
        ("See[^note].\n\n[^note]: A.\n\n[^note]: B.\n", 2, "note", "memo"),
        ("See[^note].\n\n[^note]: A.\n", 1, "note]", "note)")
    ])
    func replaceNotRenamingANoteLeavesItsMarkers(source: String, leaf: Int, old: String, new: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let relabelled = replaceFound(old, with: new, in: &document, only: leaf)
        #expect(relabelled.isEmpty)
        let paragraph = String(source.prefix { $0 != "\n" })
        let stillDefined = document.references.definesFootnote("note")
        #expect(document.content(at: 0).asInline.text.contains("[^note]") == !stillDefined)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasPrefix(paragraph + "\n"))
        #expect(!serialized.isReparsed)
    }
}
