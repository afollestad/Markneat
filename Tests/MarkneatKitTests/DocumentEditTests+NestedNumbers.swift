import Foundation
import Testing

@testable import MarkneatKit

/// The numbers a save writes in a list an edit moves: the file's own, unless the list itself gains or loses an item.
extension DocumentEditTests {
    enum ItemEdit {
        case indent, outdent, unwrap, join, split, quote
    }

    @Test(arguments: [
        (ItemEdit.indent, 1, "- a\n- c\n  1. m\n  3. n\n", "- a\n  - c\n    1. m\n    3. n\n"),
        (.outdent, 1, "- a\n  - c\n    1. m\n    3. n\n", "- a\n- c\n  1. m\n  3. n\n"),
        // The item after it, which goes in it, keeps its nested list's numbers too.
        (.outdent, 1, "- a\n  - c\n  - d\n    1. m\n    3. n\n", "- a\n- c\n  - d\n    1. m\n    3. n\n"),
        (.outdent, 1, "- a\n- c\n\n  1. m\n  3. n\n", "- a\n\nc\n\n1. m\n3. n\n"),
        (.unwrap, 0, "- c\n  1. m\n  3. n\n", "c\n\n1. m\n3. n\n"),
        (.join, 1, "- a\n- c\n  1. m\n  3. n\n", "- ac\n  1. m\n  3. n\n"),
        (.join, 2, "- a\n  1. m\n- c\n  1) x\n  3) y\n", "- a\n  1. mc\n\n  1) x\n  3) y\n"),
        (.split, 0, "- ac\n  1. m\n  3. n\n", "- a\n- c\n  1. m\n  3. n\n"),
        (.quote, 0, "1. m\n3. n\n", "> 1. m\n> 3. n\n")
    ])
    func aListMovedWholeKeepsItsNumbers(edit: ItemEdit, index: Int, markdown: String, expected: String) {
        checkNumbers(after: edit, at: index, in: markdown, expected: expected)
    }

    @Test(arguments: [
        // Lists that meet number on from each other.
        (ItemEdit.outdent, 0, "- c\n  1. m\n  3. n\n\n7. x\n9. y\n", "c\n\n1. m\n2. n\n3. x\n4. y\n"),
        // The list an item leaves, and the one it joins.
        (.outdent, 1, "- a\n  1. c\n  3. m\n  5. n\n", "- a\n- c\n  1. m\n  2. n\n"),
        (.indent, 3, "- a\n  1. m\n  3. n\n- c\n", "- a\n  1. m\n  2. n\n  3. c\n"),
        (.indent, 1, "1. a\n3. c\n   1. m\n   3. n\n5. d\n", "1. a\n   1. c\n      1. m\n      3. n\n2. d\n"),
        (.unwrap, 1, "- a\n  1. c\n  3. m\n  5. n\n", "- a\n\n  c\n  1. m\n  2. n\n")
    ])
    func aListThatGainsOrLosesAnItemRenumbers(edit: ItemEdit, index: Int, markdown: String, expected: String) {
        checkNumbers(after: edit, at: index, in: markdown, expected: expected)
    }

    func checkNumbers(after edit: ItemEdit, at index: Int, in markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let done = switch edit {
        case .indent: document.indentItem(at: index)
        case .outdent: document.outdentItem(at: index)
        case .unwrap: document.unwrapStart(at: index)
        case .join: document.mergeWithPrevious(at: index) != nil
        case .split: document.split(at: DocumentPosition(index: index, offset: 1)) != nil
        case .quote: document.apply(.quote, to: index..<document.leaves.count) != nil
        }
        #expect(done)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(written(document)))))
    }

    @Test(arguments: [
        ("- a\n- c\n  1. m\n  3. n\n", 1..<2, 0, 0, "- c\n  1. m\n  3. n\n- a\n"),
        ("- a\n- c\n  1. m\n  3. n\n- e\n", 1..<2, 1, 1, "- a\n  - c\n    1. m\n    3. n\n- e\n"),
        ("- a\n  - c\n    1. m\n    3. n\n- e\n", 1..<2, 5, 0, "- a\n- e\n- c\n  1. m\n  3. n\n"),
        ("1. a\n3. c\n   1. m\n   3. n\n5. e\n", 1..<2, 0, 0, "1. c\n   1. m\n   3. n\n2. a\n3. e\n"),
        ("p\n\n> 1. m\n> 3. n\n", 1..<3, 0, 0, "> 1. m\n> 3. n\n\np\n"),
        ("x\n\np\n\n1. m\n3. n\n", 1..<4, 0, 0, "p\n\n1. m\n3. n\n\nx\n"),
        // The unit's own list, joining no other.
        ("p\n\n5. m\n6. n\n", 1..<3, 0, 0, "5. m\n6. n\n\np\n"),
        ("p\n\n5. m\n8. n\n", 1..<3, 0, 0, "5. m\n8. n\n\np\n"),
        ("- a\n\n5. m\n", 1..<2, 1, 1, "- a\n\n  5. m\n"),
        ("p\n\n5. m\n8. n\n\nq\n", 1..<4, 0, 0, "5. m\n8. n\n\nq\n\np\n")
    ])
    func aListInAUnitThatMovesKeepsItsNumbers(markdown: String, blocks: Range<Int>, slot: Int, depth: Int, expected: String) throws {
        try checkNumbers(moving: blocks, to: slot, depth: depth, in: markdown, expected: expected)
    }

    @Test(arguments: [
        // One it takes only some items of, or that joins another.
        ("p\n\n5. m\n6. n\n7. o\n", 2..<4, 0, 0, "1. n\n2. o\n\np\n\n5. m\n"),
        ("5. m\n6. n\n\np\n\n1. a\n", 0..<2, 4, 0, "p\n\n1. a\n2. m\n3. n\n"),
        ("- a\n- b\n\n5. m\n", 2..<3, 1, 0, "- a\n- m\n- b\n"),
        // The list an item leaves, and the one it joins.
        ("1. a\n3. b\n5. c\n\np\n", 1..<2, 4, 0, "1. a\n2. c\n\np\n\n1. b\n"),
        ("1. a\n3. b\n\np\n\n4. x\n8. y\n", 1..<2, 4, 0, "1. a\n\np\n\n4. x\n5. b\n6. y\n"),
        // A list cut in two, and lists that meet: where the unit was, and above and below a list it takes whole.
        ("p\n\n1. a\n3. b\n7. c\n", 0..<1, 2, 0, "1. a\n\np\n\n2. b\n3. c\n"),
        ("1. a\n3. b\n\np\n\n5. c\n9. d\n", 2..<3, 5, 0, "1. a\n2. b\n3. c\n4. d\n\np\n"),
        ("1. a\n2. b\n3. c\n\n- x\n- y\n\n5. d\n9. e\n", 4..<7, 3, 0, "1. a\n2. b\n3. c\n4. y\n5. d\n6. e\n\n- x\n"),
        ("x\n\np\n\n1. m\n3. n\n\ny\n\n2. q\n6. r\n", 1..<4, 5, 0, "x\n\ny\n\np\n\n1. m\n2. n\n3. q\n4. r\n"),
        // One it takes only the first item of.
        ("q\n\n3. c\n7. d\n9. e\n\nz\n", 0..<2, 5, 0, "3. d\n4. e\n\nz\n\nq\n\n3. c\n")
    ])
    func aListAUnitChangesRenumbers(markdown: String, blocks: Range<Int>, slot: Int, depth: Int, expected: String) throws {
        try checkNumbers(moving: blocks, to: slot, depth: depth, in: markdown, expected: expected)
    }

    @Test
    func aListStillToBeRenumberedRenumbersOnceMoved() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- c\n  1. m\n  2. x\n  3. n\n"))
        document.deleteBlocks(3..<4)
        document.move(document.moveUnit(at: 1), to: 0, in: [])
        #expect(written(document) == "- c\n  1. m\n  2. n\n- a\n")
    }

    @Test(arguments: [
        ("1. a\n3. b\n", "- x\n", 0, 1, "1. ax\n3. b\n"),
        ("1. ab\n3. c\n", "- x\n", 0, 1, "1. axb\n3. c\n"),
        ("1. a\n3. b\n", "- x\n", 1, 0, "1. a\n3. xb\n"),
        ("1. a\n3. b\n", "- x\n  1. m\n  3. n\n", 0, 1, "1. ax\n   1. m\n   3. n\n3. b\n"),
        // A paste that adds an item.
        ("1. a\n5. b\n", "- x\n- y\n", 0, 1, "1. ax\n2. y\n3. b\n"),
        ("1. a\n3. ***\n5. b\n", "- x\n", 1, 1, "1. a\n2. ___\n3. x\n4. b\n")
    ])
    func aListRenumbersOnlyWhenAPasteAddsAnItem(markdown: String, pasted: String, index: Int, offset: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.paste(DocumentFragment(markdown: pasted), at: DocumentPosition(index: index, offset: offset))
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(written(document)))))
    }

    @Test(arguments: [(0, 1), (2, 0)])
    func anItemMovedOutOfAListRunningOnPastAnEmptyParagraphStartsAnother(index: Int, left: Int) {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n\nz\n"))
        document.split(at: DocumentPosition(index: 0, offset: 1))
        document.exitContainer(at: 1)
        document.move(document.moveUnit(at: index), to: 4, in: [])
        let items = [left, 3].map { document.leaves[$0].containers.listItem }
        #expect(items[0]?.listID != items[1]?.listID)
        #expect(document.shownNumber(ofItemAt: 0, around: 3) == 1)
        #expect(readsBack(document))
    }

    /// Moves `blocks`, widened to a unit, to before leaf `slot`, inside the first `depth` containers open there.
    func checkNumbers(moving blocks: Range<Int>, to slot: Int, depth: Int, in markdown: String, expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(covering: blocks)
        let parent = try #require(document.dropParents(at: slot, for: unit).first { $0.count == depth })
        document.move(unit, to: slot, in: parent)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(written(document)))))
    }
}
