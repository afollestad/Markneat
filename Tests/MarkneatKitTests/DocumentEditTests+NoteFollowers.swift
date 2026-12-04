import Foundation
import Testing

@testable import MarkneatKit

/// An edit leaving a note ending in paragraph text keeps the untouched block under it, which the note would then take in
/// on the next read, out of it; a block that reads as itself there keeps its bytes.
extension DocumentEditTests {
    /// An edit leaving a note ending in a paragraph keeps the paragraph or link's definition right under it out of the
    /// note: the blank line before the note's fence or code deleted, a line typed after its code, or its code deleted.
    @Test(arguments: [
        ("[^1]: A.\n\n    ```\n    f\n    ```\npara\n", 8..<9, ""),
        ("- [^1]: A.\n\n      ```\n      f\n      ```\n  para\n- next\n", 8..<9, ""),
        ("[^1]: A.\n\n    code\n[l]: /url\n\nSee [x][l].\n", 8..<9, ""),
        ("[^1]: A.\n\n    code\n[l]: /url\n\nSee [x][l].\n", 18..<18, "\nlazy"),
        ("[^1]: A.\n\n    code\npara\n", 8..<18, ""),
        ("[^1]: A.\n\n    B.\n\n        code\npara\n", 16..<30, ""),
        ("[^1]: A.\n\n    > q\n\n        code\npara\n", 17..<31, ""),
        ("[^1]: A.\n\n    - i\n\n          code\npara\n", 17..<33, ""),
        ("[^1]: A.\n\n        code\npara\n", 5..<22, ""),
        ("[^1]: A.\n\n        code\n[l]: /u\n\nSee [x][l].\n", 5..<22, ""),
        ("[^1]: A.\n\n    ```\n    f\n    ```\nHead\n===\n", 8..<9, ""),
        ("[^1]: A.\n\n    ```\n    f\n    ```\n---\n", 8..<9, ""),
        ("[^1]: A.\n\n    code\nHead\n===\n", 8..<18, ""),
        ("- [^1]: A.\n\n      code\n  Head\n  ===\n", 8..<18, ""),
        ("[^1]: A.\n\n    ```\n    f\n    ```\n<span>\n", 8..<9, ""),
        ("[^1]: A.\n\n    code\n<span>\n", 8..<18, "")
    ])
    func anEditToANoteKeepsTheTextUnderItOutOfIt(_ source: String, range: Range<Int>, typed: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let before = document.leaves.count
        let replaced = document.replaceText(in: range, ofLeaf: 0, with: typed)
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.leaves.count == before)
        #expect(saved.document.leaves.map(\.kind) == read.leaves.map(\.kind))
        #expect(saved.document.references.sources == read.references.sources)
        #expect(MarkdownSerializer.serialize(saved.document).bytes == saved.bytes)
    }

    /// An edit leaving a note in an item ending in a paragraph keeps the text after the item, which a lazy line of the
    /// note would reach, out of it.
    @Test(arguments: [
        ("- [^1]: Note.\n\n      More.\nPara.\n", 11..<12, ""), ("- [^1]: Note.\n\n      More.\nPara.\n", 11..<17, ""),
        ("1. [^1]: Note.\n\n       More.\nPara.\n", 22..<22, "\nlazy"), ("- [^1]: Note.\n\n          code\nPara.\n", 11..<12, ""),
        ("- [^1]: Note.\n\n      More.\n[a]: /u\n", 11..<12, ""),
        ("- [^1]: Note.\n\n      More.\n| a | b |\n| - | - |\n", 11..<12, ""),
        ("- - [^1]: Note.\n\n        More.\n  Para.\n", 11..<12, ""),
        ("- [^1]: Note.\n\n      More.\nHead\n===\n", 11..<12, ""),
        ("- [^1]: A.\n\n      ```\n      f\n      ```\nHead\n===\n", 8..<9, "")
    ])
    func anEditToANoteInAnItemKeepsTheTextAfterItOutOfIt(_ source: String, range: Range<Int>, typed: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let before = document.leaves.count
        let replaced = document.replaceText(in: range, ofLeaf: 0, with: typed)
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.leaves.count == before)
        #expect(saved.document.leaves.map(\.kind) == read.leaves.map(\.kind))
        #expect(saved.document.references.sources == read.references.sources)
        #expect(MarkdownSerializer.serialize(saved.document).bytes == saved.bytes)
    }

    /// A block under a note that reads as its own block there whatever the note ends in (a divider or an HTML block that
    /// interrupts a paragraph, a table, a setext heading or a definition after the note's code) keeps its bytes when the
    /// note is typed in: no blank line loosening the list it's in, no divider respelled.
    @Test(arguments: [
        ("- [^1]: Note.\n  * * *\n- b\n", 0),
        ("[^1]: Note.\n* * *\n", 0),
        ("[^1]: Note.\n- - -\n", 0),
        ("[^1]: Note.\n<div>\nhi\n</div>\n", 0),
        ("- [^1]: Note.\n  ___\n- b\n", 0),
        ("[^1]: Note.\n\n    More.\n---\n", 0),
        ("- [^1]: Note.\n\n      More.\n  ---\n- b\n", 0),
        ("[^1]: Note.\n\n    More.\n| a | b |\n| - | - |\n", 0),
        ("[^1]: Note.\n| a | b |\n| - | - |\n| 1 | 2 |\n", 0),
        ("[^1]: Note.\n\n    More.\nHead\n===\n", 0),
        ("[^1]: Note.\n\n    More.\n[b]: /v\n\nSee [x][b].\n", 0),
        ("- a\n  - [^1]: Note.\n  <div>\n- b\n", 1),
        ("- [^1]: Note.\n***\n- b\n", 0),
        ("> [^1]: Note.\n<div>\n", 0),
        ("- [^1]: Note.\n\n          code\n  [b]: /v\n  | a | b |\n  | - | - |\n- b\n", 0)
    ])
    func aBlockReadingAsItselfUnderANoteKeepsItsBytes(_ source: String, _ leaf: Int) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: 11..<11, ofLeaf: leaf, with: "x")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == source.replacingOccurrences(of: "Note.", with: "Note.x"))
        #expect(!saved.isReparsed)
    }

    /// A definition edited under a note's later paragraph is written with no blank line before it: it reads as its own
    /// block there.
    @Test func aDefinitionEditedUnderANoteKeepsItsPlace() {
        let source = "[^1]: Note.\n\n    More.\n[b]: /v\n\nSee [x][b].\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: 7..<7, ofLeaf: 1, with: "z")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == source.replacingOccurrences(of: "/v", with: "/vz"))
        #expect(!saved.isReparsed)
    }

    /// A link's definition typed after a note's code keeps the block under it out of the definition's paragraph: the
    /// block gets a blank line, and reads back as it was.
    @Test(arguments: [
        ("- [^1]: Note.\n\n          code\nPara.\n", LeafKind.paragraph),
        ("[^1]: Note.\n\n        code\n<span>\n", LeafKind.htmlBlock),
        ("[^1]: Note.\n\n        code\n---\n", LeafKind.thematicBreak)
    ])
    func aDefinitionTypedAfterANotesCodeKeepsTheBlockUnderIt(_ source: String, _ kind: LeafKind) throws {
        var document = MarkdownParser.parse(SourceBuffer(source))
        guard case .text(let text) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("note without text")
            return
        }
        let end = text.utf16.count
        let replaced = document.replaceText(in: end..<end, ofLeaf: 0, with: "\n[b]: /v")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        let last = try #require(reread.leaves.map { $0 }.last)
        #expect(last.kind == kind)
        #expect(last.containers.depth == 0)
    }

    /// A paragraph outside a note's item, which GitHub reads as its own, gets a blank line when an edit leaves the note
    /// ending in a later paragraph that would take it in as a lazy line; one GitHub already read as the note's keeps its
    /// bytes.
    @Test(arguments: [
        ("- [^1]: Note.\n\n          code\nPara.\n", 25, "\n\n    more", "- [^1]: Note.\n\n          code\n\n      more\n\nPara.\n"),
        ("- [^1]: Note.\n\n      More.\nPara.\n", 11, "x", "- [^1]: Note.x\n\n      More.\nPara.\n")
    ])
    func aParagraphOutsideANotesItemStaysAsGitHubReadIt(_ source: String, _ offset: Int, _ typed: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: offset..<offset, ofLeaf: 0, with: typed)
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
    }

    /// A later paragraph of a note in an item with lines outside it (lazy ones) is no part of the note: typing in the note
    /// writes those lines back as they were, not under the item's prefixes, where they'd read as a heading or a table.
    @Test(arguments: [
        "- [^1]: Note.\n\n      More.\n  lazy\nHead\n===\n",
        "- [^1]: Note.\n\n      More.\n  lazy\n| a | b |\n| - | - |\n"
    ])
    func aNotesLazyParagraphKeepsItsLines(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: 11..<11, ofLeaf: 0, with: "x")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == source.replacingOccurrences(of: "Note.", with: "Note.x"))
        #expect(!saved.isReparsed)
    }

    /// A paragraph outside a note's item that GitHub read as a lazy line of the note in the file keeps its bytes after
    /// edits that only pass through a state where it wasn't (a label deleted and typed again, an indent typed and taken
    /// back), with no save between.
    @Test(arguments: [
        ([(2..<3, ""), (2..<2, "2")], "- [^2]: Note.\n\n      More.\nPara.\n"),
        ([(1..<2, ""), (1..<1, "^")], "- [^1]: Note.\n\n      More.\nPara.\n"),
        ([(13..<13, " "), (13..<14, "")], "- [^1]: Note.\n\n      More.\nPara.\n")
    ])
    func aParagraphGitHubReadAsTheNotesKeepsItsBytesAcrossEdits(_ edits: [(Range<Int>, String)], _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("- [^1]: Note.\n\n      More.\nPara.\n"))
        for (range, typed) in edits {
            let replaced = document.replaceText(in: range, ofLeaf: 0, with: typed)
            #expect(replaced)
        }
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
    }

    /// A block the parse never folds into a note (a link's definition, a table, a setext heading, a paragraph with lazy
    /// lines), right under a note an edit left ending in a paragraph that GitHub would read it lazily into, gets a blank
    /// line.
    @Test(arguments: [
        ("[^1]: Note.\n\n        code\n[a]: /u\n\nSee [x][a].\n", "more\n\n[a]: /u\n"),
        ("[^1]: Note.\n\n        code\n| a | b |\n| - | - |\n", "more\n\n| a | b |\n"),
        ("[^1]: Note.\n\n        code\nHead\n===\n", "more\n\nHead\n===\n"),
        ("- [^1]: Note.\n\n          code\n  Para.\nlz\n- b\n", "more\n\n  Para.\n")
    ])
    func aBlockGitHubWouldReadIntoAnEditedNoteGetsABlankLine(_ source: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        guard case .text(let text) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("note without text")
            return
        }
        let end = text.utf16.count
        let replaced = document.replaceText(in: end..<end, ofLeaf: 0, with: "\n\n    more")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).contains(expected))
    }

    /// A note outside the item of a note a lazy line is typed at the end of stays a note: it gets a blank line.
    @Test func aNoteOutsideANotesItemStaysANoteAfterALazyLine() {
        var document = MarkdownParser.parse(SourceBuffer("- [^1]: Note.\n\n      More.\n[^2]: Two.\n\nSee [^1] [^2].\n"))
        guard case .text(let text) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("note without text")
            return
        }
        let end = text.utf16.count
        let replaced = document.replaceText(in: end..<end, ofLeaf: 0, with: "\nlz")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.references.footnotes.contains("^2"))
    }

    /// A note ending in an empty quote, its own line of `>`, keeps the item it loses its blank line above out of it: that
    /// line is no blank line, which would have ended the note.
    @Test(arguments: ["[^1]: Note.\n\n    >\n2. item\n", "- [^1]: Note.\n\n      >\n  2. item\n- b\n"])
    func aNoteEndingInAnEmptyQuoteKeepsTheItemUnderItOut(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let note = document.leaves.map(\.kind).firstIndex(of: .raw(.footnoteDefinition)) ?? 0
        let replaced = document.replaceText(in: 11..<12, ofLeaf: note, with: "")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.leaves.map { $0 }.contains { $0.kind == .paragraph && String(utf8: read.source.bytes[$0.bodyRange]).contains("item") })
    }

    /// A blank line written before a block outside a note's item, an edit having left the note taking it in, goes again
    /// once a later edit leaves the note not taking it in, with no save between.
    @Test func aBlankLineBeforeABlockOutsideANotesItemGoesWithTheEditThatNeededIt() {
        let source = "- a\n  1. b\n     * [^1]: Note.\n\n           | a |\n           | - |\n     Para.\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        guard let note = document.leaves.map(\.kind).firstIndex(of: .raw(.footnoteDefinition)),
              case .text(let text) = LeafContentReader.content(of: document.leaves[note], in: document) else {
            Issue.record("no note")
            return
        }
        let end = text.utf16.count
        let typed = document.replaceText(in: end..<end, ofLeaf: note, with: "x")
        let deleted = document.replaceText(in: end..<(end + 1), ofLeaf: note, with: "")
        #expect(typed && deleted)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == source)
    }

    /// Return at a definition's end, which leaves its text ending in a blank line, writes one blank line before the
    /// block under it, not two: that line is blank, unlike a note's own line of `>`.
    @Test(arguments: [
        ("- [a]: /u\n  - b\n- c\n\n[x][a]\n", "- [a]: /u\n\n  -\n- c\n\n[x][a]\n"),
        ("- [^1]: Note.\n  - b\n- c\n", "- [^1]: Note.\n\n  -\n- c\n"),
        ("[^1]: Note.\n- b\n", "[^1]: Note.\n\n-\n"),
        ("> [^1]: Note.\n> - b\n", "> [^1]: Note.\n>\n> -\n")
    ])
    func returnAtADefinitionsEndWritesOneBlankLine(_ source: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        guard case .text(let text) = LeafContentReader.content(of: document.leaves[0], in: document) else {
            Issue.record("definition without text")
            return
        }
        let end = text.utf16.count
        let returned = document.replaceText(in: end..<end, ofLeaf: 0, with: "\n")
        let deleted = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(returned && deleted)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
        #expect(!saved.isReparsed)
    }
}
