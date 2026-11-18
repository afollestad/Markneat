import Foundation
import Testing

@testable import MarkneatKit

/// Moving blocks: by a step (⌥⌘↑ and ⌥⌘↓) and by a drop into the containers at a slot.
extension DocumentEditTests {
    @Test(arguments: [
        ("- a\n- b\n- c\n", 2, false, "- a\n- c\n- b\n"),
        ("- a\n  - a1\n- b\n", 0, true, "- b\n- a\n  - a1\n"),
        ("P\n\n- a\n- b\n\nQ\n", 0, true, "- a\n- b\n\nP\n\nQ\n"),
        ("- p\n  - c\n  - d\n", 1, false, "- c\n- p\n  - d\n"),
        ("- p\n  - c\n- q\n", 1, true, "- p\n- c\n- q\n"),
        ("x\n\n> a\n>\n> b\n", 1, false, "x\n\na\n\n> b\n"),
        ("Before\n\n| a | b |\n| - | - |\n| 1 | 2 |\n", 3, false, "| a | b |\n| - | - |\n| 1 | 2 |\n\nBefore\n"),
        ("1. a\n2. b\n3. c\n", 0, true, "1. b\n2. a\n3. c\n")
    ])
    func stepsMoveTheBlockPastItsNeighbor(markdown: String, index: Int, down: Bool, expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(at: index)
        let step = try #require(document.step(unit, down: down))
        document.move(unit, to: step.slot, in: step.parent)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func stepsStopAtTheDocumentsEdges() {
        let document = MarkdownParser.parse(SourceBuffer("A\n\nB\n"))
        #expect(document.step(document.moveUnit(at: 0), down: false) == nil)
        #expect(document.step(document.moveUnit(at: 1), down: true) == nil)
    }

    @Test
    func aUnitTakesItsItemWholeAndAContainerOnlyItFills() {
        let document = MarkdownParser.parse(SourceBuffer("- a\n  - b\n\n  more\n- c\n\n> q\n"))
        #expect(document.moveUnit(at: 0) == MoveUnit(range: 0..<3, depth: 0))
        #expect(document.moveUnit(at: 1) == MoveUnit(range: 1..<2, depth: 1))
        #expect(document.moveUnit(at: 2) == MoveUnit(range: 2..<3, depth: 1))
        #expect(document.moveUnit(at: 4) == MoveUnit(range: 4..<5, depth: 0))
    }

    @Test
    func aBlockDroppedBetweenItemsCutsTheListAndMovingItAwayJoinsItAgain() throws {
        var document = MarkdownParser.parse(SourceBuffer("Para\n\n1. a\n2. b\n"))
        let unit = document.moveUnit(at: 0)
        let parents = document.dropParents(at: 2, for: unit)
        #expect(parents.map(\.count) == [0, 1])
        let landed = document.move(unit, to: 2, in: parents[0])
        #expect(written(document) == "1. a\n\nPara\n\n2. b\n")
        #expect(readsBack(document))
        document.move(document.moveUnit(covering: landed), to: 0, in: [])
        #expect(readsBack(document))
        let lists = Set((1..<3).compactMap { document.leaves[$0].containers.listItem?.listID })
        #expect(lists.count == 1)
    }

    @Test
    func aDropDeeperJoinsTheContainersOpenAboveTheSlot() {
        var document = MarkdownParser.parse(SourceBuffer("Para\n\n> quoted\n\nAfter\n"))
        let unit = document.moveUnit(at: 0)
        let parents = document.dropParents(at: 2, for: unit)
        #expect(parents.map(\.count) == [0, 1])
        document.move(unit, to: 2, in: parents[1])
        #expect(written(document) == "> quoted\n>\n> Para\n\nAfter\n")
        #expect(readsBack(document))
    }

    /// Front matter is front matter only at the top of the file: it doesn't move, and nothing moves above it.
    @Test
    func frontMatterStaysFirst() {
        let document = MarkdownParser.parse(SourceBuffer("---\ntitle: x\n---\n\n# Heading\n\nText\n"))
        #expect(document.leaves[0].kind == .frontMatter)
        #expect(document.step(document.moveUnit(at: 1), down: false) == nil)
        #expect(document.step(document.moveUnit(at: 0), down: true) == nil)
        #expect(document.dropParents(at: 0, for: document.moveUnit(at: 2)).isEmpty)
        #expect(document.dropParents(at: 3, for: document.moveUnit(at: 0)).isEmpty)
        #expect(!document.dropParents(at: 1, for: document.moveUnit(at: 2)).isEmpty)
    }

    /// A table moved into a tight item, right after its text, starts a table there with no blank line before it.
    @Test
    func aTableAfterItsItemsTextStaysTight() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n| h |\n| - |\n| 1 |\n"))
        let unit = document.moveUnit(at: 1)
        let parent = document.dropParents(at: 1, for: unit).last ?? []
        document.move(unit, to: 1, in: parent)
        #expect(written(document) == "- a\n  | h |\n  | - |\n  | 1 |\n")
        #expect(readsBack(document))
    }

    @Test
    func nothingDropsBetweenATablesRows() {
        let document = MarkdownParser.parse(SourceBuffer("P\n\n| a |\n| - |\n| 1 |\n"))
        #expect(document.dropParents(at: 3, for: document.moveUnit(at: 0)).isEmpty)
    }

    /// A document with every kind of container, for the exhaustive checks.
    static let containers = """
        # Title

        Intro

        - a
          - a1
          - a2

          more
        - [ ] b

        > quoted
        >
        > - q1
        > - q2

        1. one
        2. two
           1. two.one

        | h |
        | - |
        | 1 |

        ---

        End

        """

    /// Every block stepped both ways, and dropped at every slot into every container open there: each result saves as
    /// Markdown that reads back as the model.
    @Test
    func everyMoveReadsBack() {
        let markdown = Self.containers
        let base = MarkdownParser.parse(SourceBuffer(markdown))
        for index in 0..<base.leaves.count {
            let unit = base.moveUnit(at: index)
            for down in [false, true] {
                var document = base
                if let step = document.step(unit, down: down) {
                    document.move(unit, to: step.slot, in: step.parent)
                    #expect(readsBack(document), "leaf \(index) \(down ? "down" : "up"):\n\(written(document))")
                }
            }
            for slot in 0...base.leaves.count where slot <= unit.range.lowerBound || slot >= unit.range.upperBound {
                for parent in base.dropParents(at: slot, for: unit) {
                    var document = base
                    document.move(unit, to: slot, in: parent)
                    #expect(readsBack(document), "leaf \(index) to \(slot) at depth \(parent.count):\n\(written(document))")
                }
            }
        }
    }

    /// A table moved to open a list item, its header starting with a box, keeps the box in its text: written as it was,
    /// the box would read as the item's checkbox.
    @Test(arguments: ["[x] a | b", "[ ] a | b"])
    func aTableOpeningAnItemKeepsABoxInItsHeader(header: String) {
        var document = MarkdownParser.parse(SourceBuffer(header + "\n--- | ---\n\npara\n\n- first\n- second\n"))
        document.move(0..<2, to: 3, replacingFrames: 0, with: document.leaves[3].containers)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == "para\n\n- | \(header) |\n  --- | ---\n\n  first\n- second\n")
        #expect(!serialized.isReparsed)
    }
}
