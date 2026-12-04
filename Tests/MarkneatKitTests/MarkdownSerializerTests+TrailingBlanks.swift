import Foundation
import Testing

@testable import MarkneatKit

/// Blocks that write nothing at a file's end (empty paragraphs: the one the editor makes there for the caret, or one
/// Return left at the end) aren't written, so the file stays as it was until one is typed in.
extension MarkdownSerializerTests {
    /// The file is written as it was, an open fence too (closed only for a block after it), and an empty paragraph typed
    /// in gets the separator it needs, whether the file was saved in between or not.
    @Test(arguments: [
        ("Intro.", "Intro.\n\nAfter\n"),
        ("Intro.\n\n```\ncode\n```\n", "Intro.\n\n```\ncode\n```\n\nAfter\n"),
        ("Intro.\n\n```\ncode\n", "Intro.\n\n```\ncode\n```\n\nAfter\n"),
        ("| a |\n| - |\n| b |\n", "| a |\n| - |\n| b |\n\nAfter\n"),
        ("Intro.\n\n---\n\n\n", "Intro.\n\n---\n\nAfter\n\n\n")
    ])
    func emptyParagraphsAtTheEndWriteNothing(_ markdown: String, _ typed: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let end = document.leaves.count
        document.insert([(kind: .paragraph, content: .inline(.empty)), (kind: .paragraph, content: .inline(.empty))], at: end, containers: .root)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == markdown)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.count == end + 2)

        for var edited in [document, saved.document] {
            edited.delete((end + 1)..<(end + 2))
            edited.replaceContent(at: end, with: .inline(InlineContent(text: "After")))
            let written = MarkdownSerializer.serialize(edited)
            #expect(String(utf8: written.bytes) == typed)
            #expect(!written.isReparsed)
            #expect(written.unverified.isEmpty)
        }
    }

    /// A file of nothing, or of blank lines, given an empty paragraph to type in, is written as it was.
    @Test(arguments: ["", "\n\n", "   \n"])
    func aBlankFileWithAnEmptyParagraphIsWrittenAsItWas(_ markdown: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: document.leaves.count, containers: .root)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == markdown)
        #expect(saved.document.leaves.count == 1)
    }

    /// A paragraph at the end showing nothing a file holds (spaces) writes nothing, and keeps what it shows through the
    /// save, as the view does.
    @Test
    func aParagraphOfSpacesAtTheEndKeepsThemThroughASave() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n"))
        document.insert([(kind: .paragraph, content: .inline(InlineContent(text: "  ")))], at: 1, containers: .root)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "Intro.\n")
        #expect(PlainTextProjection.text(of: saved.document.content(at: 1)) == "  ")
    }

    /// An empty paragraph in an item after its code writes nothing at the end either, and typed in, is more of the item.
    @Test
    func anEmptyParagraphInAnItemAtTheEndWritesNothing() {
        let markdown = "- item\n\n  ```\n  code\n  ```\n"
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.insertParagraph(after: document.leaves.count - 1)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == markdown)
        var edited = saved.document
        edited.replaceContent(at: edited.leaves.count - 1, with: .inline(InlineContent(text: "After")))
        let written = MarkdownSerializer.serialize(edited)
        #expect(String(utf8: written.bytes) == "- item\n\n  ```\n  code\n  ```\n\n  After\n")
        #expect(!written.isReparsed)
    }

    /// An empty paragraph at the end of an item whose number a save widened takes the item as written, so typed in after
    /// the save, it's written at the item's new column, in it.
    @Test
    func anEmptyParagraphInARenumberedItemTakesItsNewColumn() {
        let items = (1...9).map { "\($0). i\($0)" }.joined(separator: "\n")
        var document = MarkdownParser.parse(SourceBuffer(items + "\n\n   ```\n   code\n   ```\n"))
        let code = document.leaves.count - 1
        document.insertParagraph(after: code)
        let split = document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(split != nil)
        var saved = MarkdownSerializer.serialize(document).document
        let empty = saved.leaves.count - 1
        #expect(saved.leaves[empty].containers == saved.leaves[empty - 1].containers)
        #expect(saved.emptyParagraph(after: empty - 1) == empty)
        saved.replaceContent(at: empty, with: .inline(InlineContent(text: "xyz")))
        let written = MarkdownSerializer.serialize(saved)
        #expect(String(utf8: written.bytes).hasSuffix("10. i9\n\n    ```\n    code\n    ```\n\n    xyz\n"))
        #expect(!written.isReparsed)
    }

    /// An empty paragraph a save wrote as a blank line, which an edit then leaves at the end, writes nothing either, and
    /// typed in after the next save, is written as a paragraph of its own.
    @Test
    func anEmptyParagraphLeftAtTheEndAfterASaveWritesNothing() {
        var document = MarkdownParser.parse(SourceBuffer("A\n\nB\n"))
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: 1, containers: .root)
        document = MarkdownSerializer.serialize(document).document
        document.delete(2..<3)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "A\n")
        var edited = saved.document
        edited.replaceContent(at: 1, with: .inline(InlineContent(text: "After")))
        #expect(String(utf8: MarkdownSerializer.serialize(edited).bytes) == "A\n\nAfter\n")
    }

    /// A save read back as other blocks (`isReparsed`) keeps the empty paragraph at the end when it opens no container,
    /// for the caret in it; one in an item goes, since the file's items may be other items now.
    @Test(arguments: [("See <span>x</span> now.\n", true), ("- See <span>x</span> now.\n", false)])
    func aSaveReadBackKeepsAnEmptyParagraphAtTheEndOutsideContainers(_ markdown: String, _ kept: Bool) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let content = try #require(document.content(at: 0).inline)
        document.replaceContent(at: 0, with: .inline(content.replacing(7..<7, with: ">")))
        let empty = document.insertParagraph(after: 0)
        let id = document.leaves[empty].id
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves.contains { $0.id == id } == kept)
    }

    /// A paragraph emptied at the end, which a save doesn't write, keeps none of the old file's lines: the new file is
    /// shorter, and a later edit making it a note would read its old range against it.
    @Test func anEmptiedLastParagraphKeepsNoLinesOfTheOldFile() throws {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\nA paragraph long enough to reach past the saved file.\n"))
        let replaced = document.replaceText(in: 0..<53, ofLeaf: 1, with: "")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        let last = try #require(saved.document.leaves.map { $0 }.last)
        guard case .edited(let body) = last.body else {
            Issue.record("the emptied paragraph isn't edited")
            return
        }
        #expect(body.writtenAt == nil)
        #expect(body.writtenIn == nil)
    }
}
