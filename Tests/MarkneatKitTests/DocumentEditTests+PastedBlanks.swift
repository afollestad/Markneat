import Foundation
import Testing

@testable import MarkneatKit

/// Pastes that once left a block showing nothing (an empty item, an empty paragraph) at the start of a container more of
/// which follows: the file writes no block there, so the view showed one a reload dropped.
extension DocumentEditTests {
    /// Blocks a paste puts in a pasted empty item (those pasted after it, or the rest of the target item gone with it) are
    /// the item's first: the file writes no empty block before them, so the paste leaves none, and ends where it would
    /// have been.
    @Test(arguments: [
        ("-   -\n", "1)\n\n   x\n", DocumentPosition(index: 0, offset: 0), "-   - x\n", DocumentPosition(index: 0, offset: 1)),
        ("- ***\n", "-\n\nx\n", DocumentPosition(index: 0, offset: 0), "- x\n- ___\n", DocumentPosition(index: 0, offset: 1)),
        ("- a\n-\n- b\n", "-\n\nx\n", DocumentPosition(index: 1, offset: 0), "- a\n- x\n- b\n", DocumentPosition(index: 1, offset: 1)),
        ("- ab\n", "-\n\nx\n", DocumentPosition(index: 0, offset: 1), "- a\n- xb\n", DocumentPosition(index: 1, offset: 1)),
        ("- a\n\n  more\n", "- x\n-\n", DocumentPosition(index: 0, offset: 1), "- ax\n\n- more\n", DocumentPosition(index: 1, offset: 0)),
        // An empty item nested in a pasted one stays, with what follows it in the outer item but not in it.
        ("- a\n-\n- b\n", "- -\n  - y\n", DocumentPosition(index: 1, offset: 0), "- a\n- -\n  - y\n- b\n", DocumentPosition(index: 2, offset: 1)),
        ("- a\n-\n- b\n", "- -\n  > q\n", DocumentPosition(index: 1, offset: 0), "- a\n- -\n  > q\n- b\n", DocumentPosition(index: 2, offset: 1)),
        // The rest of the target item, gone with the last pasted item, still meets the list pasted at its end.
        ("- ab\n  - m\n", "-\n\nx\n- y\n  - n\n", DocumentPosition(index: 0, offset: 2), "- ab\n- x\n- y\n  - n\n  - m\n",
         DocumentPosition(index: 3, offset: 1))
    ])
    func blocksPastedIntoAPastedEmptyItemAreItsFirst(
        source: String,
        pasted: String,
        position: DocumentPosition,
        expected: String,
        end: DocumentPosition
    ) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.paste(DocumentFragment(markdown: pasted), at: position) == end)
        #expect(DocumentEditFuzzTests.emptiesFollowedInTheirContainers(document).isEmpty)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(document.leaves.map(\.kind) == MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).leaves.map(\.kind))
    }

    /// A copy from an item's text end carries the item with an empty first paragraph; pasted where more blocks go into
    /// the item, that paragraph goes, as the file has no block there (and one copied first, at a paragraph's end, too).
    @Test(arguments: [
        ("- a\n\nb\n\n- c\n", DocumentPosition(index: 2, offset: 0), "- a\n\nb\n\n- b\n- c\n", DocumentPosition(index: 3, offset: 0)),
        ("- a\n\nb\n\n- ***\n", DocumentPosition(index: 2, offset: 0), "- a\n\nb\n\n- b\n- ___\n\n- ___\n", DocumentPosition(index: 3, offset: 0)),
        ("x\n\ny\n\n- b\n", DocumentPosition(index: 1, offset: 1), "x\n\ny\n\n- yb\n", DocumentPosition(index: 2, offset: 1))
    ])
    func copiesFromAnItemsEndLeaveNoEmptyParagraphInIt(source: String, copiedTo: DocumentPosition, expected: String, end: DocumentPosition) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let copy = document.fragment(from: DocumentPosition(index: 0, offset: 1), to: copiedTo)
        #expect(document.paste(copy, at: DocumentPosition(index: 2, offset: 0)) == end)
        #expect(DocumentEditFuzzTests.emptiesFollowedInTheirContainers(document).isEmpty)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(document.leaves.map(\.kind) == MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)).leaves.map(\.kind))
    }

    /// ⌘D copies a paragraph emptied in the middle of an item as it is: one writing nothing after more of its item isn't
    /// its first block, which the copy would drop.
    @Test
    func duplicatesKeepAParagraphEmptiedInTheMiddleOfAnItem() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  b\n\n  c\n"))
        let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
        #expect(emptied)
        #expect(document.duplicate(0..<3) == 3..<6)
        #expect((3..<6).map { document.content(at: $0).length } == [1, 0, 1])
    }

    /// Pasted blocks showing nothing (a copied space, a paragraph break, an empty item) never start a container more of
    /// which follows, however many there are, nor leave a paragraph emptied before starting one (the rest of the target
    /// item gone with them): the file has no block there. A paste whose blocks all go ends where they would have been,
    /// and one ending on a block that went, at the start of the block that took its place.
    @Test
    func pastedBlankBlocksNeverStartAContainer() {
        let space = BlankPaste.copy("a b\n", (spot(0, 1), spot(0, 2)))
        let paragraphBreak = BlankPaste.copy("p\n\nq\n\nr\n", (spot(0, 1), spot(2, 0)), blanking: 1)
        let emptyItem = BlankPaste.copy("-\n\nx\n", (spot(0, 0), spot(1, 0)))
        let spaces = BlankPaste.copy("- y\n- z\n", (spot(0, 0), spot(1, 3)), blanking: 1, with: "   ")
        let table = "- | a |\n  | - |\n  | 1 |\n"
        let cases = [
            BlankPaste(fragment: space, source: "- ***\n", position: spot(0, 0), expected: "- ___\n", end: spot(0, 0)),
            BlankPaste(fragment: space, source: table, position: spot(0, 0), expected: table, end: spot(0, 0)),
            BlankPaste(fragment: space, source: "- a\n- ***\n", position: spot(1, 0), expected: "- a\n- ___\n", end: spot(1, 0)),
            BlankPaste(fragment: paragraphBreak, source: "- z\n", position: spot(0, 0), expected: "- z\n", end: spot(0, 0)),
            BlankPaste(fragment: emptyItem, source: "- ab\n\n  more\n", position: spot(0, 2), expected: "- ab\n\n- more\n", end: spot(1, 0)),
            BlankPaste(fragment: spaces, source: "- ab\n\n  more\n", position: spot(0, 2), expected: "- aby\n\n- more\n", end: spot(1, 0)),
            BlankPaste(
                fragment: DocumentFragment(markdown: "- x\n-\n"), source: "- a\n\n  b\n\n  c\n", emptied: 1, position: spot(0, 1),
                expected: "- ax\n\n- c\n", end: spot(1, 0)
            ),
            BlankPaste(
                fragment: DocumentFragment(markdown: "x\n\n- y\n-\n"), source: "- a\n  - n\n\n    m\n", emptied: 1, position: spot(0, 1),
                expected: "- ax\n- y\n\n- - m\n", end: spot(2, 0)
            )
        ]
        for paste in cases {
            var document = MarkdownParser.parse(SourceBuffer(paste.source))
            if let leaf = paste.emptied {
                _ = document.replaceText(in: 0..<document.content(at: leaf).length, ofLeaf: leaf, with: "")
            }
            #expect(document.paste(paste.fragment, at: paste.position) == paste.end, "\(paste.source.debugDescription)")
            #expect(DocumentEditFuzzTests.emptiesFollowedInTheirContainers(document).isEmpty)
            let serialized = MarkdownSerializer.serialize(document)
            #expect(String(utf8: serialized.bytes) == paste.expected)
            #expect(!serialized.isReparsed)
            #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
        }
    }

    /// A paste beside an item that drops blocks it can't show (an empty item, and the emptied paragraph that would have
    /// started the item after it) ends at the last block it keeps, and settles the lists around those alone.
    @Test
    func aPasteBesideAnItemEndsAtTheLastBlockItKeeps() {
        var document = MarkdownParser.parse(SourceBuffer("- ***\n- b\n"))
        let copied = BlankPaste.copy("-\n\np\n\nx\n", (spot(0, 0), spot(2, 1)), blanking: 1)
        #expect(document.paste(copied, at: spot(0, 1)) == spot(1, 1))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "- ***\n- x\n- b\n")
        #expect(!serialized.isReparsed)
    }

    /// A paste leaves the blocks after what it put in place alone, even a paragraph emptied at an item's start, which
    /// is the user's.
    @Test
    func aPasteLeavesTheBlocksAfterItAlone() {
        // The scan ends where the paste does, however many of its blocks were dropped: the emptied paragraph after it
        // stays.
        for (copied, lengths) in [
            (BlankPaste.copy("-\n\nx\n", (spot(0, 0), spot(1, 0))), [1, 0, 0, 1]),
            (BlankPaste.copy("-\n\np\n\nx\n", (spot(0, 0), spot(2, 1)), blanking: 1), [1, 1, 0, 1])
        ] {
            var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n\n  c\n"))
            let emptied = document.replaceText(in: 0..<1, ofLeaf: 1, with: "")
            #expect(emptied)
            document.paste(copied, at: spot(0, 1))
            #expect(document.leaves.indices.map { document.content(at: $0).length } == lengths)
            #expect(document.leaves[2].containers.frames.map(\.id) == document.leaves[3].containers.frames.map(\.id))
        }
    }
}

/// A paste of blocks that show nothing, and the document it should leave.
private struct BlankPaste {
    let fragment: DocumentFragment
    let source: String
    var emptied: Int?
    let position: DocumentPosition
    let expected: String
    let end: DocumentPosition

    /// The copy of `range` in `source`, its leaf `leaf` given `text` first.
    static func copy(
        _ source: String,
        _ range: (from: DocumentPosition, upTo: DocumentPosition),
        blanking leaf: Int? = nil,
        with text: String = ""
    ) -> DocumentFragment {
        var document = MarkdownParser.parse(SourceBuffer(source))
        if let leaf {
            _ = document.replaceText(in: 0..<document.content(at: leaf).length, ofLeaf: leaf, with: text)
        }
        return document.fragment(from: range.from, to: range.upTo)
    }
}

private func spot(_ index: Int, _ offset: Int) -> DocumentPosition {
    DocumentPosition(index: index, offset: offset)
}
