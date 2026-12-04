import Foundation
import Testing

@testable import MarkneatKit

/// A footnote that runs on past its first paragraph saves as one note, and indented code an edit puts right under a
/// note saves as code, not as more of the note.
extension DocumentEditTests {
    private static let longNote = "[^1]: A.\n\n    B.\n"

    /// Indented code put under a note saves fenced, which no note takes in; once the code's own neighbor in the file ends
    /// the note, as the parse read it, it saves indented as it was.
    @Test(arguments: ["[^1]: A.\n\nAfter.\n", "[^1]: A.\n", "- [^1]: A.\n"])
    func indentedCodeUnderANoteSavesFenced(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let containers = document.leaves[0].containers
        document.insert([(kind: .code(.indented), content: .text("let x = 1"))], at: 1, containers: containers)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).contains("```"))
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.leaves.map(\.kind.name).prefix(2) == ["raw", "code"])
        #expect(!saved.isReparsed)
    }

    @Test
    func codeANoteEndsBeforeSavesAsItWas() {
        let source = "[^1]: A.\n  \n    code\n"
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.map(\.kind) == [.raw(.footnoteDefinition), .code(.indented)])
        document.replaceContent(at: 1, with: .text("other"))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "[^1]: A.\n  \n    other\n")
        #expect(!saved.isReparsed)
    }

    /// Code after a leaf no definition by cmark's labels opens (`[^ 1]:`), which takes nothing in, saves as it was once
    /// the leaf is edited.
    @Test
    func codeAfterALeafOpeningNoNoteSavesAsItWas() {
        var document = MarkdownParser.parse(SourceBuffer("[^ 1]: A.\n\n    B.\n"))
        #expect(document.leaves.map(\.kind) == [.raw(.footnoteDefinition), .code(.indented)])
        document.replaceContent(at: 0, with: .text("[^ 1]: A!"))
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "[^ 1]: A!\n\n    B.\n")
        #expect(!saved.isReparsed)
    }

    /// A note running on, its opening broken mid-edit (`[` or `^` deleted, a space in its label, the label backspaced
    /// away), saves as the blocks the file then reads, so mending it makes it one note again, where reading the file
    /// again would part it for good.
    @Test(arguments: [
        EditAndMend(edit: 0..<1, with: "", mend: 0..<0, with: "["),
        EditAndMend(edit: 1..<2, with: "", mend: 1..<1, with: "^"),
        EditAndMend(edit: 3..<3, with: " ", mend: 3..<4, with: ""),
        EditAndMend(edit: 2..<3, with: "", mend: 2..<2, with: "1")
    ])
    func aLongNoteWithItsOpeningBrokenSavesAndMends(_ change: EditAndMend) {
        var document = MarkdownParser.parse(SourceBuffer(Self.longNote))
        let broke = document.replaceText(in: change.edit, ofLeaf: 0, with: change.editText)
        #expect(broke)
        let broken = MarkdownSerializer.serialize(document)
        #expect(!broken.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: broken.bytes)).leaves.count == 2)
        document = broken.document
        let mended = document.replaceText(in: change.mend, ofLeaf: 0, with: change.mendText)
        #expect(mended)
        expectSavedWithoutReparsing(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes))
        #expect(read.leaves.map(\.kind) == [.raw(.footnoteDefinition)])
    }

    /// Indented code after a note an edit left reading as blocks ending in code saves fenced, which would otherwise run
    /// on into that code: put there, or there already, past a blank line that ended the note.
    @Test(arguments: [(Self.longNote, true), ("[^1]: A.\n\n    B.\n  \n    code\n", false)])
    func codeAfterABrokenNoteEndingInCodeSavesFenced(_ source: String, inserts: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let deleted = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        #expect(deleted)
        if inserts {
            document.insert([(kind: .code(.indented), content: .text("let x = 1"))], at: 1, containers: document.leaves[0].containers)
        }
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).contains("```"))
        #expect(!saved.isReparsed)
    }

    /// Code put after a leaf whose last note would take it in saves fenced, and stays code: one the leaf's first line
    /// opens none of (`[^a b]:`), or one an edit put after another (which the file reads as a leaf of its own).
    @Test(arguments: ["[^a b]: A.\n[^2]: B.", "[^1]: A.\n\n[^2]: B."])
    func codeAfterALeafsLastNoteSavesFenced(_ text: String) {
        var document = MarkdownParser.parse(SourceBuffer("[^1]: A.\n"))
        document.replaceContent(at: 0, with: .text(text))
        document.insert([(kind: .code(.indented), content: .text("x"))], at: 1, containers: document.leaves[0].containers)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes).contains("```"))
        #expect(saved.document.leaves.last?.kind.name == "code")
    }

    /// A leaf the file reads as blocks no broken note would hold is read again on save, as the file now reads it: a
    /// note an edit parted (a blank line with too few spaces), its label holding a form feed (no line end); a later note
    /// in a broken one's leaf parted so; text typed after a broken note past a blank line; and a broken note whose text
    /// the file shows otherwise than as written (an entity, a link), as a broken one-paragraph note is.
    @Test(arguments: [
        "[^1]: A.\n\n    B.\n  \n    C.", "[^a\u{0C}b]: A.\n\n    B.\n  \n    C.", "^1]: A.\n\n[^2]: B.\n\n    C.\n  \n    D.",
        "^1]: A.\n\nTyped paragraph.\n\n# Heading", "[&amp; A.\n\n    B.", "[^1](u)]: A.\n\n    B.", "&eacute;^1]: A.\n\n    B.",
        "^1]: A.\n\n    B.\nlazy &amp;", "# [^1]: A.\n\n    B.", "<div>^1]: A.\n\n    B."
    ])
    func aLeafReadingAsBlocksNoNoteHoldsIsReadAgain(_ text: String) {
        var document = MarkdownParser.parse(SourceBuffer(Self.longNote))
        document.replaceContent(at: 0, with: .text(text))
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.leaves.count > 1)
    }

    /// A link's definition (or a note's) whose label a blank line typed into it parts, which then defines nothing in the
    /// file, is read again on save, the model's definitions with it.
    @Test(arguments: ["[a]: /u\n\nSee [q].\n", "[^1]: A.\n\nSee [q].\n"])
    func aDefinitionALabelsBlankLinePartsIsReadAgain(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let replaced = document.replaceText(in: 1..<2, ofLeaf: 0, with: "\n\n    q")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.document.references.sources == MarkdownParser.parse(SourceBuffer(bytes: saved.bytes)).references.sources)
    }

    /// A link's definition an edit left ending in indented code, before an untouched paragraph whose first line, a lazy
    /// one, is indented as much, which the file then reads as more of the code, is read again on save; empty paragraphs
    /// between them, blank lines in the file, don't end the code.
    @Test(arguments: [
        ("[a]:\n/u\n    x\ny\n", 0), ("- [a]:\n  /u\n      x\n  y\n", 0), ("[a]:\n/u\n    x\ny\n", 2),
        ("- [a]:\n  /u\n      x\n  y\n", 1)
    ])
    func codeAnEditEndsADefinitionWithTakingTheParagraphAfterIsReadAgain(_ source: String, emptyBetween: Int) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.map(\.kind) == [.raw(.referenceDefinition), .paragraph])
        let replaced = document.replaceText(in: 5..<5, ofLeaf: 0, with: "\n    ")
        #expect(replaced)
        for _ in 0..<emptyBetween {
            document.insert([(kind: .paragraph, content: .inline(.empty))], at: 1, containers: document.leaves[0].containers)
        }
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// Typing in a note in an item of a list long enough that its save reads a narrowed window, with a line of spaces
    /// after the note, which ends it where an empty line wouldn't, saves without reading the file again.
    @Test(arguments: [" ", "  "])
    func aNoteInANarrowedListBeforeALineOfSpacesSavesUnread(_ spaces: String) {
        let items = (1...35).map { "  - item \($0)\n" }.joined()
        let tail = (1...35).map { "  - tail \($0)\n" }.joined()
        let source = "See [^1].\n\n- outer\n" + items + "  - [^1]: A.\n" + spaces + "\n        code\n" + tail
        var document = MarkdownParser.parse(SourceBuffer(source))
        let note = document.leaves.map(\.kind).firstIndex(of: .raw(.footnoteDefinition)) ?? 0
        #expect(document.leaves[note + 1].kind == .code(.indented))
        let replaced = document.replaceText(in: 8..<8, ofLeaf: note, with: "x")
        #expect(replaced)
        Self.expectSavedAsTheFileReads(document, reparses: false)
    }

    /// An item numbered past 1 written right under a definition, a note's lazy line or a link's, which it would continue
    /// as it can't interrupt a paragraph, gets a blank line before it.
    @Test(arguments: [
        "- a\n  1. item 1\n  2. [^n1]: Note.\n\n         para\n     lazy\n  3. item 3\n  4. item 4\n",
        "- a\n  1. item 1\n  2. [^n1]: Note.\n  3. item 3\n  4. item 4\n",
        "- a\n  1. item 1\n  2. [n1]: /u\n  3. item 3\n  4. item 4\n"
    ])
    func anItemOutdentedFromUnderADefinitionKeepsTheNextItem(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let definition = document.leaves.map(\.kind).firstIndex { $0.isDefinition } ?? 0
        let outdented = document.outdentItem(at: definition)
        #expect(outdented)
        Self.expectSavedAsTheFileReads(document, reparses: false)
    }

    /// A note ending in code or a fence it took in can't take in an item written under it, which gets no blank line
    /// before it: the tight list it's in stays tight.
    @Test(arguments: [
        "- [^1]: A.\n\n      code\n  2. b\n  3. c\n", "- [^1]: A.\n\n      ```\n      x\n      ```\n  2. b\n  3. c\n"
    ])
    func anItemUnderANoteEndingInCodeStaysTight(_ source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let item = document.leaves.count - 2
        let replaced = document.replaceText(in: 0..<0, ofLeaf: item, with: "z")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == source.replacingOccurrences(of: "2. b", with: "2. zb"))
    }

    /// A line typed after a note's code, which an item right under it, numbered past 1 or empty, would continue, gets a
    /// blank line between them, as does a definition typed after the code, or an HTML block, which runs on to a blank
    /// line.
    @Test(arguments: [
        ("[^1]: A.\n\n    code\n2. b\n3. c\n", "\nlazy"), ("- [^1]: A.\n\n      code\n  2. b\n  3. c\n", "\nlazy"),
        ("[^1]: A.\n\n    code\n-\n", "\nlazy"), ("[^1]: A.\n\n    code\n2. b\n3. c\n", "\n[a]: /u"),
        ("[^1]: A.\n\n    code\n2. b\n3. c\n", "\n<div>")
    ])
    func textTypedAfterANotesCodeKeepsTheItemUnderIt(_ source: String, typed: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let length = document.leaves[0].summary.displayLength
        let replaced = document.replaceText(in: length..<length, ofLeaf: 0, with: typed)
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        // The items under the note, as many as before.
        func items(_ document: MarkdownDocument) -> Int {
            document.leaves.map(\.containers.depth).filter { $0 > document.leaves[0].containers.depth }.count
        }
        #expect(items(read) == items(MarkdownParser.parse(SourceBuffer(source))))
        #expect(saved.document.leaves.map(\.kind) == read.leaves.map(\.kind))
    }

    /// A note's text ending in a blank line already ends its last paragraph: the item under it is kept as written.
    @Test
    func anItemUnderANoteEndingInABlankLineKeepsItsMarker() {
        var document = MarkdownParser.parse(SourceBuffer("[^1]: A.\n\n    code\n02. b\n03. c\n"))
        document.replaceContent(at: 0, with: .text("[^1]: A.\n\n    code\nlazy\n\n"))
        let saved = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(saved.hasSuffix("\n02. b\n03. c\n"))
    }

    /// Return in the paragraph between a note's code and a table saves as the file reads: the note holds its code.
    @Test
    func returnBeforeATableAfterANotesCodeSavesAsTheFileReads() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n\n[^1]: A.\n\n        code\nPara.\n| a | b |\n| - | - |\n"))
        let paragraph = document.leaves.map(\.kind).lastIndex(of: .paragraph) ?? 0
        let split = document.split(at: DocumentPosition(index: paragraph, offset: 2))
        #expect(split != nil)
        Self.expectSavedAsTheFileReads(document, reparses: false)
    }

    /// A broken note naming a link the document defines elsewhere, which the file shows as a link, is read again on
    /// save, as text the model keeps as written.
    @Test(arguments: ["^1]: See [x].\n\n    B.", "^1]: A.\n\n    B.\nsee [x]"])
    func aBrokenNoteNamingALinkIsReadAgain(_ text: String) {
        var document = MarkdownParser.parse(SourceBuffer(Self.longNote + "\n[x]: /u\n"))
        document.replaceContent(at: 0, with: .text(text))
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A note broken mid-edit whose lazy line opened another (`lazy\n[^2]: c`), which the file then reads as a
    /// paragraph's text, defining nothing, is read again on save, the model's labels with it.
    @Test
    func aBrokenNoteHoldingANoteALazyLineOpenedIsReadAgain() throws {
        var document = MarkdownParser.parse(SourceBuffer("See [^2].\n\n[^1]: a\n\n    b\nlazy\n[^2]: c\n"))
        #expect(document.leaves.count == 2)
        #expect(document.references.footnotes.count == 2)
        let text = document.content(at: 1).asText
        let label = try #require(text.range(of: "1]"))
        let start = text.utf16.distance(from: text.startIndex, to: label.lowerBound) + 1
        let broke = document.replaceText(in: start..<start, ofLeaf: 1, with: " ")
        #expect(broke)
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(saved.document.references.footnotes.isEmpty)
    }

    /// A long note broken mid-edit, whose text is checked as a paragraph's, saves as the blocks it reads as.
    @Test
    func aLongBrokenNoteSaves() {
        let lines = (0..<4_000).map { "    Line \($0)\nlazy \($0)" }.joined(separator: "\n\n")
        var document = MarkdownParser.parse(SourceBuffer("[^1]: A.\n\n" + lines + "\n"))
        #expect(document.leaves.count == 1)
        let deleted = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        #expect(deleted)
        #expect(!MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A note's later blocks are its text: typing in them, at the top level or in an item, saves the note as one.
    @Test(arguments: ["", "- "])
    func typingInANotesLaterBlocksSavesItWhole(_ marker: String) throws {
        let indent = String(repeating: " ", count: marker.count)
        let source = Self.longNote.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
            line.isEmpty ? "" : (index == 0 ? marker : indent) + line
        }.joined(separator: "\n")
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.count == 1)
        let text = document.content(at: 0).asText
        let range = try #require(text.range(of: "B."))
        let start = text.utf16.distance(from: text.startIndex, to: range.lowerBound)
        let replaced = document.replaceText(in: start..<(start + 1), ofLeaf: 0, with: "Revised b")
        #expect(replaced)
        expectSavedWithoutReparsing(document)
        let read = MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes))
        #expect(read.leaves.count == 1)
    }

    /// A note moved into an item takes its blocks with it, its blank lines left empty, which an item's note goes on
    /// through. (A quote's blank lines hold its `>`, which ends a note: moved into one, the note's later blocks read as
    /// code there, and the save reads the file again.)
    @Test
    func aNoteMovedIntoAnItemKeepsItsBlocks() {
        var document = MarkdownParser.parse(SourceBuffer(Self.longNote + "\n- item\n"))
        document.move(0..<1, to: 2, replacingFrames: 0, with: document.leaves[1].containers)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "- item\n\n  [^1]: A.\n\n      B.\n")
        #expect(!saved.isReparsed)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(read.leaves.map(\.kind) == [.paragraph, .raw(.footnoteDefinition)])
    }

    /// A box put on a note's line keeps the note on a line of its own; one taken off a link's definition after it, which
    /// then opens a note (`BlockWalker.isFootnoteDefinition(_:path:)`), reads the file again, the labels with it.
    @Test(arguments: [
        ("- [ ] [^1]: A.\n", nil, true), ("- [^1]: A.\n", false, false), ("- [x] \n  [^1]: A.\n", nil, false),
        ("- [^1]: A.\n", true, false), ("- [ ] [^1]: A.\n  [^2]: B.\n", nil, true), ("- [^1]: A.\n  [^2]: B.\n", false, false)
    ])
    func aBoxPutOnOrTakenOffANotesLineSavesAsTheFileReads(_ source: String, task: Bool?, reparses: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.setTask(task, ofItemAt: 0, around: 0)
        Self.expectSavedAsTheFileReads(document, reparses: reparses)
    }

    /// A block put before a link's definition after a box, which then reads as a paragraph's text, reads the file again.
    @Test
    func aBlockPutBeforeTheTextAfterABoxSavesAsTheFileReads() {
        var document = MarkdownParser.parse(SourceBuffer("- [ ] [^1]: A.\n"))
        #expect(document.leaves.map(\.kind) == [.raw(.referenceDefinition)])
        document.insert([(kind: .paragraph, content: .inline(InlineContent(plain: "First")))], at: 0, containers: document.leaves[0].containers)
        Self.expectSavedAsTheFileReads(document, reparses: true)
    }

    /// A link's definition after a box, `[^1]:` opening it as a footnote's would, stays on the box's line as an edit
    /// around it writes it afresh: on a line of its own it would open a note.
    @Test(arguments: [
        ("- b\n- [ ] [^1]: A.\n", "- [ ] [^1]: A.\n"), ("Para\n- [ ] [^1]: A.\n", "- [ ] [^1]: A.\n"),
        ("1. b\n2. [ ] [^1]: A.\n", "1. [ ] [^1]: A.\n")
    ])
    func aLinksDefinitionAfterABoxStaysOnItsLine(_ source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(0..<1)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == expected)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.map(\.kind) == [.raw(.referenceDefinition)])
    }

    /// Code under a link's definition after a box, which takes nothing in, stays indented as an edit writes them afresh;
    /// and one holding `[x]`, which on the box's line would check the box, keeps a line of its own.
    @Test
    func aLinksDefinitionAfterABoxTakesNoCodeAndChecksNoBox() {
        var toggled = MarkdownParser.parse(SourceBuffer("- [ ] [^1]: A.\n\n      code\n"))
        toggled.setTask(true, ofItemAt: 0, around: 0)
        let saved = MarkdownSerializer.serialize(toggled)
        #expect(String(utf8: saved.bytes) == "- [x] [^1]: A.\n\n      code\n")
        #expect(!saved.isReparsed)
        for source in ["- b\n- [ ] \n  [x]: /u\n", "- b\n- [ ] [^1]: /u \"[x]\"\n"] {
            var below = MarkdownParser.parse(SourceBuffer(source))
            below.delete(0..<1)
            let written = String(utf8: MarkdownSerializer.serialize(below).bytes)
            #expect(written.hasPrefix("- [ ] \n"), "\(source.debugDescription): \(written.debugDescription)")
        }
    }

    private static func expectSavedAsTheFileReads(
        _ document: MarkdownDocument,
        reparses: Bool,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed == reparses, sourceLocation: sourceLocation)
        let read = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
        #expect(saved.document.leaves.map(\.kind) == read.leaves.map(\.kind), sourceLocation: sourceLocation)
        #expect(saved.document.references.footnotes == read.references.footnotes, sourceLocation: sourceLocation)
    }
}

/// An edit to a note's first line, and the one that undoes it: ranges in the leaf's text, and what replaces each.
struct EditAndMend: Sendable, CustomTestStringConvertible {
    let edit: Range<Int>
    let editText: String
    let mend: Range<Int>
    let mendText: String

    init(edit: Range<Int>, with editText: String, mend: Range<Int>, with mendText: String) {
        (self.edit, self.editText, self.mend, self.mendText) = (edit, editText, mend, mendText)
    }

    var testDescription: String { "\(edit) → \(editText.debugDescription)" }
}
