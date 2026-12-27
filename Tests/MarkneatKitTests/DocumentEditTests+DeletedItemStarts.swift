import MarkneatKit
import Testing

/// Deletes and joins that take a list item's first block: what's left of the item reads back as written.
extension DocumentEditTests {
    /// A block of the item's own left first in it is written as its first line, not with the indent it had under the
    /// block that opened the item, which the marker's line would read as code, or as another item's text.
    @Test(arguments: zip(
        [
            ("Para\n\n- b\n    - c\n\n        more\n        - d\n- e\n", DocumentPosition(index: 0, offset: 4)),
            ("- a\n- b\n    - c\n\n        more\n        - d\n", DocumentPosition(index: 0, offset: 1)),
            ("Para\n\n- b\n  - c\n\n     more\n    - d\n- e\n", DocumentPosition(index: 0, offset: 4)),
            ("Para\n\n- b\n    - c\n\n        more\n        lines\n        - d\n", DocumentPosition(index: 0, offset: 4))
        ],
        [
            "Para\n\n-   more\n\n    -   d\n- e\n",
            "- a\n  -   more\n\n      -   d\n",
            "Para\n\n- more\n\n  - d\n- e\n",
            "Para\n\n-   more\n    lines\n\n    -   d\n"
        ]
    ))
    func aBlockLeftFirstInAnItemIsWrittenAsItsFirstLine(_ deleted: (String, DocumentPosition), expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(deleted.0))
        document.delete(from: deleted.1, to: DocumentPosition(index: 2, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// Deleting two items' text whole leaves the second's rest in it: the first's emptied paragraph can't be followed by
    /// more in its item, which would read as ending there.
    @Test(arguments: ["1.  a\n2.  b\n\n    more\n", "-   a\n-   b\n\n    more\n"])
    func anEmptiedItemTakesNoRest(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(PlainTextProjection.text(of: document.content(at: 1)) == "more")
    }

    /// An emptied paragraph after its item's first block takes the next item's rest as a join would: it isn't the
    /// item's first.
    @Test
    func anEmptiedParagraphLaterInAnItemTakesTheRest() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  para\n- b\n  1. c\n- d\n"))
        document.delete(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n\n\n\n  1. c\n- d\n")
        #expect(!serialized.isReparsed)
    }

    /// An emptied nested item doesn't keep the rest from the item it's in, which takes it as a join would.
    @Test
    func anEmptiedNestedItemLeavesTheRestToItsParent() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n  - y\n- b\n  - c\n"))
        document.delete(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- a\n\n  -\n  - c\n")
        #expect(!serialized.isReparsed)
    }

    /// An emptied item keeps out of the way of the next item's nested items too, which stay where they were: lifted
    /// between it and the list's next item, they'd cut the list in two, which the model would still hold as one.
    @Test
    func anEmptiedItemLeavesTheNextItemsNestedItemsBe() {
        var document = MarkdownParser.parse(SourceBuffer("1. Step one\n2. Step two\n   - detail\n3. Step three\n"))
        document.delete(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 1, offset: 8))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "1.\n2. - detail\n3. Step three\n")
        #expect(!serialized.isReparsed)
    }

    /// Lines typed over a selection into another item go in as items of their own, and what's left of that item
    /// follows the last of them, as it would typed by hand.
    @Test(arguments: zip(
        ["- a1\n- b1\n  - nested\n", "1. a1\n2. b1\n   - nested\n3. c1\n", "- a1\n- b1\n\n  more\n"],
        ["- ax\n- y\n- z\n  - nested\n", "1. ax\n2. y\n3. z\n   - nested\n4. c1\n", "- ax\n\n- y\n\n- z\n\n  more\n"]
    ))
    func linesTypedOverAnItemsStartGoBeforeItsRest(source: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let caret = document.replaceText(from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 1, offset: 2), with: "x\ny\nz")
        #expect(caret != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// The rest moved after lines typed over a selection joins the list it meets there, as after a delete.
    @Test
    func aRestMovedAfterTypedLinesJoinsTheListItMeets() {
        var document = MarkdownParser.parse(SourceBuffer("1. Step one\n   - detail a\n   - detail b\n2. Step two\n   - detail c\n3. Step three\n"))
        #expect(document.replaceText(from: DocumentPosition(index: 2, offset: 4), to: DocumentPosition(index: 3, offset: 4), with: "x") != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
    }

    /// Nothing typed over such a selection (VoiceOver deleting it) joins the lists either side of the joint only once
    /// the rest has settled, not before the rest's nested list is lifted between them.
    @Test
    func nothingTypedOverASelectionJoinsListsOnceSettled() {
        var document = MarkdownParser.parse(SourceBuffer("1. Step one\n\nNotes here.\n\n1. Step two\n   - detail\n2. Step three\n"))
        #expect(document.replaceText(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 8), with: "") != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
    }

    /// Lines typed over a selection ending at an empty item join its list where the last line meets it.
    @Test
    func linesTypedUpToAnEmptyItemJoinItsList() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\npara\n\n-\n- c\n"))
        #expect(document.replaceText(from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 2, offset: 0), with: "x\ny") != nil)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- ax\n- y\n- c\n")
        #expect(!serialized.isReparsed)
    }

    /// Lists meeting across an emptied paragraph join only once every item has settled, not before an outer item's
    /// rest is lifted between them.
    @Test
    func listsJoinOnceEveryItemHasSettled() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n\nSome paragraph.\n\n1. c\n   - d\n   - e\n2. f\n"))
        document.delete(from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 4, offset: 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
    }

    /// Selected blocks deleted (Esc, Delete) that take an item's first block leave what's left of it as a text delete
    /// through them does: its nested items lifted into its place, or its text taken by the item before, never under a
    /// marker of its own with nothing on its line.
    @Test(arguments: zip(
        [
            ("- a\n  - b\n    - [ ] c\n", 1..<2),
            ("- a\n  1. b\n     - [ ] c\n", 1..<2),
            ("- b\n  - c\n", 0..<1),
            ("- a\n- b\n\n  more\n", 1..<2),
            ("Para\n\n- b\n  - c\n", 1..<2),
            ("| a |\n| --- |\n\n- b\n  - c\n", 1..<3)
        ],
        ["- a\n  - [ ] c\n", "- a\n  - [ ] c\n", "- c\n", "- a\n\n  more\n", "Para\n\n- c\n", "| a |\n| --- |\n\n- c\n"]
    ))
    func selectedBlocksDeletedSettleWhatsLeftOfTheirItems(_ deleted: (String, Range<Int>), expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(deleted.0))
        document.deleteBlocks(deleted.1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// The same for a join (fn-Delete at the end of the block before the item).
    @Test
    func aBlockLeftFirstByAJoinIsWrittenAsItsFirstLine() {
        var document = MarkdownParser.parse(SourceBuffer("Para one\n\n- item\n\n     more\n"))
        document.mergeWithPrevious(at: 1)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "Para oneitem\n\n- more\n")
        #expect(!serialized.isReparsed)
    }

    /// An item spaced wide from its marker and emptied keeps its text column: its marker alone moves right, where kept
    /// as written it would set the column a column past it, and a later line indented to the old one would read as
    /// more of the item. A new item after one nested four spaces in, or a tab, is such an item once saved.
    @Test(arguments: [
        ("- a\n    - x\n    - y\n- b\n", "- a\n    - x\n    -\n    - y\n- b\n"),
        ("- a\n\t- x\n\t- y\n- b\n", "- a\n\t- x\n    -\n\t- y\n- b\n")
    ])
    func anEmptiedWideItemKeepsItsTextColumn(_ markdown: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        _ = document.split(at: DocumentPosition(index: 1, offset: 1))
        _ = document.replaceText(in: 0..<0, ofLeaf: 2, with: "z")
        document = MarkdownSerializer.serialize(document).document
        _ = document.replaceText(in: 0..<1, ofLeaf: 2, with: "")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// So does one with indented code in it after a blank line, as pandoc writes items (`-   a`), or a tab after its marker.
    @Test(arguments: [
        ("-   a\n\n        code\n", "  -\n        code\n"), ("1.  a\n\n        code\n", " 1.\n        code\n"),
        ("*\ta\n\n        code\n", "  *\n        code\n"), ("1.\ta\n\n        code\n", " 1.\n        code\n")
    ])
    func anEmptiedWideItemKeepsItsCode(_ markdown: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        _ = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// One whose marker shares its line with another item's keeps its written spacing: moved right, its marker's spaces
    /// would be the other item's, past its text column, and read as indented code there.
    @Test(arguments: [("-   -   a\n    -   b\n", "-   -\n    -   b\n"), ("1.  1.  a\n    2.  b\n", "1.  1.\n    2.  b\n")])
    func anEmptiedItemOpeningOnAnotherItemsLineKeepsItsSpacing(_ markdown: String, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        _ = document.replaceText(in: 0..<1, ofLeaf: 0, with: "")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }
}
