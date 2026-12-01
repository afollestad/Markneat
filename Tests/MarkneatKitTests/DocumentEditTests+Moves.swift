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
        ("1. a\n2. b\n3. c\n", 0, true, "1. b\n2. a\n3. c\n"),
        ("- x\n\n> q1\n>\n> q2\n", 2, false, "- x\n\n> q2\n>\n> q1\n")
    ])
    func stepsMoveTheBlockPastItsNeighbor(markdown: String, index: Int, down: Bool, expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(at: index)
        let step = try #require(document.step(unit, down: down))
        document.move(unit, to: step.slot, in: step.parent)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// A block moved up to open its item loses the indent it had past the item's text (spaces before a table row, a
    /// partly consumed tab's columns, which no kept prefix holds, a fence's own): the item would count it toward its
    /// text, which the blocks after it would then fall short of.
    @Test(arguments: [
        ("- a\n\n\tb\n", "- b\n\n  a\n"),
        ("1. a\n\n\tb\n", "1. b\n\n   a\n"),
        ("- a\n\n\tTitle\n\t===\n", "- Title\n    ===\n\n  a\n"),
        ("- a\n\n\t```\n\tx\n\t```\n", "- ```\n  x\n  ```\n\n  a\n"),
        ("- a\n\n    ```\n    x\n    ```\n", "- ```\n  x\n  ```\n\n  a\n"),
        ("- a\n\n   | x | y |\n   | - | - |\n", "- | x | y |\n   | - | - |\n\n  a\n")
    ])
    func aBlockMovedUpToOpenItsItemLosesItsIndent(markdown: String, expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(at: 1)
        let step = try #require(document.step(unit, down: false))
        document.move(unit, to: step.slot, in: step.parent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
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

    /// A block moved into or out of an item, where taking it away joins that item's list to the one before, lands in
    /// the list as it is now: under the list's old identity, the file would read one list where the model held two.
    @Test(arguments: [
        ("- a\n- b\n\npara\n\n- c\n\n- d\n", 2, 4, "- a\n- b\n\n- c\n\n  para\n\n- d\n"),
        ("- a\n\npara\n\n- b\n- c\n", 1, 3, "- a\n- b\n\n  para\n- c\n"),
        ("p\n\n1. a\n2. b\n\nq\n\n1. c\n", 3, 5, "p\n\n1. a\n2. b\n3. c\n\n   q\n")
    ])
    func aBlockLandsInItsItemsListAsItIsNow(markdown: String, leaf: Int, slot: Int, expected: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(at: leaf)
        let parent = try #require(document.dropParents(at: slot, for: unit).last)
        document.move(unit, to: slot, in: parent)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(expected))))
    }

    /// Selected blocks that take a quote or an item with them, filling only part of it, take all of it: the rest left
    /// behind would be the same quote or item in another place.
    @Test(arguments: [
        ("> q1\n>\n> q2\n\np\n\nz\n", 1..<3, 0..<3),
        ("p\n\n> q1\n>\n> q2\n", 0..<2, 0..<3),
        ("- a\n  - b\n- c\n\np\n", 1..<4, 0..<4),
        ("- a\n\n  more\n- b\n", 1..<3, 0..<3)
    ])
    func selectedBlocksTakeTheirContainersWhole(markdown: String, selected: Range<Int>, moved: Range<Int>) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.moveUnit(covering: selected) == MoveUnit(range: moved, depth: 0))
    }

    @Test
    func aQuotePartlySelectedMovesWhole() {
        var document = MarkdownParser.parse(SourceBuffer("> q1\n>\n> q2\n\np\n\nz\n"))
        document.move(document.moveUnit(covering: 1..<3), to: 4, in: [])
        #expect(written(document) == "z\n\n> q1\n>\n> q2\n\np\n")
        #expect(readsBack(document))
    }

    /// Items moved with a block after them stay apart from the list below: landing right above an item, they're a list
    /// of their own, and joining the list they land in, they cut it there.
    @Test
    func itemsMovedWithABlockAfterThemStayApartFromTheListBelow() {
        var document = MarkdownParser.parse(SourceBuffer("- [ ] t\n- u\n\np\n"))
        document.move(document.moveUnit(covering: 1..<3), to: 0, in: [])
        #expect(written(document) == "- u\n\np\n\n- [ ] t\n")
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer("- u\n\np\n\n- [ ] t\n"))))
    }

    @Test(arguments: [
        ("- a\n- b\n- c\n\npara\n", 2..<4, 1, "- a\n- c\n\npara\n\n- b\n"),
        ("- a\n- b\n\npara\n\n- c\n", 1..<3, 1, "- a\n- b\n\npara\n\n- c\n")
    ])
    func itemsMovedWithABlockAfterThemCutTheListTheyJoin(markdown: String, covering: Range<Int>, slot: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.move(document.moveUnit(covering: covering), to: slot, in: [])
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(expected))))
    }

    /// Items moved with a whole list after them that reads as theirs join it where they land.
    @Test(arguments: [("1. a\n2. b\n3. c\n\n- x\n- y\n\n1. d\n", 4..<6), ("* a\n* b\n\n- x\n- y\n\n* d\n", 3..<5)])
    func itemsMovedWithAListAfterThemJoinIt(markdown: String, covering: Range<Int>) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unit = document.moveUnit(covering: covering)
        let step = try #require(document.step(unit, down: false))
        document.move(unit, to: step.slot, in: step.parent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Ordered items moved with an empty paragraph after them keep counting on in the list they join.
    @Test
    func orderedItemsMovedWithAnEmptyParagraphKeepTheirNumbers() throws {
        var document = MarkdownParser.parse(SourceBuffer("3. a\n4. b\n5. c\n"))
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: 2, containers: .root)
        let unit = document.moveUnit(covering: 1..<3)
        let step = try #require(document.step(unit, down: false))
        document.move(unit, to: step.slot, in: step.parent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasPrefix("3. b\n"))
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// An empty paragraph after them (the one Return leaves) writes nothing, so it parts them from no list.
    @Test
    func itemsMovedWithAnEmptyParagraphAfterThemStayInTheListTheyJoin() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n- c\n\nq\n"))
        document.insert([(kind: .paragraph, content: .inline(.empty))], at: 3, containers: .root)
        document.move(document.moveUnit(covering: 2..<4), to: 1, in: [])
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: MarkdownSerializer.serialize(document).bytes))))
        #expect(Set((0..<3).compactMap { document.leaves[$0].containers.listItem?.listID }).count == 1)
    }

    @Test
    func nothingDropsBetweenATablesRows() {
        let document = MarkdownParser.parse(SourceBuffer("P\n\n| a |\n| - |\n| 1 |\n"))
        #expect(document.dropParents(at: 3, for: document.moveUnit(at: 0)).isEmpty)
    }

    /// A document with every kind of container, blocks of most kinds (code fenced and indented, HTML, an image, a table,
    /// a divider, a link definition), and links and images among its text, for the exhaustive checks.
    static let containers = """
        # Title

        Intro with a [link](https://example.com "Example"), a [reference][r] and ![an icon](icon.png).

        - a
          - a1
          - a2

          more
        - [ ] b
          ```swift
          let b = 1
          ```

        > quoted
        >
        > - q1
        > - q2

        <div align="center">
        <b>HTML</b>
        </div>

        ![A picture](picture.png)

        1. one
        2. two
           1. two.one

        ```
        code
        ```

            indented code

        | h |
        | - |
        | 1 |

        ---

        End

        [r]: https://example.org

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

    /// Front matter ⌘D copied below the real one (where it's no front matter to Markdown) doesn't move, by itself or in
    /// a selection that starts above it, as a drag that reads the unit once as it starts says too.
    @Test
    func frontMatterPastTheTopDoesntMove() {
        var document = MarkdownParser.parse(SourceBuffer("---\nt: 1\n---\n\nPara.\n\nEnd.\n"))
        _ = document.duplicate(0..<1)
        #expect(document.leaves[1].kind == .frontMatter)
        for unit in [document.moveUnit(at: 1), document.moveUnit(covering: 1..<3)] {
            let facts = document.dragFacts(for: unit)
            #expect(!facts.isMovable)
            #expect(document.step(unit, down: true) == nil)
            #expect(document.dropParents(at: document.leaves.count, for: unit, facts: facts).isEmpty)
            #expect(document.dropParents(at: document.leaves.count, for: unit).isEmpty)
        }
    }

    /// A table's rows, found by bisection, are the run of leaves around a row that share its table, as walking out from
    /// it finds them: tables at the document's edges, one right after another, and one inside a list item among them.
    @Test
    func tableRowsAreTheRunAroundARow() {
        let table = { (name: String) in "| \(name) | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n" }
        let document = MarkdownParser.parse(SourceBuffer(
            table("a") + "\n" + table("c") + "\npara\n\n- item\n\n" + table("d").split(separator: "\n").map { "  \($0)" }.joined(separator: "\n")
                + "\n\n" + table("e")
        ))
        let leaves = document.leaves
        #expect(Set((0..<leaves.count).compactMap { leaves[$0].kind.tableID }).count == 4)
        for index in 0..<leaves.count {
            guard let table = leaves[index].kind.tableID else {
                #expect(document.tableRows(around: index) == nil, "leaf \(index)")
                continue
            }
            var lower = index
            var upper = index + 1
            while lower > 0, leaves[lower - 1].kind.tableID == table {
                lower -= 1
            }
            while upper < leaves.count, leaves[upper].kind.tableID == table {
                upper += 1
            }
            #expect(document.tableRows(around: index) == lower..<upper, "leaf \(index)")
        }
        #expect(document.tableRows(around: leaves.count) == nil)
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

    /// A unit whose last blocks are the first items of another list takes them as a list of their own, numbered as they
    /// show; the items it leaves stay that list, which counts on from its start, as when its first items are deleted.
    /// Under one identity in two places, the file would read them otherwise.
    @Test(arguments: [
        ("p\n\n1. a\n2. b\n\nq\n\n3. c\n4. d\n", 1..<5, 0, "1. a\n2. b\n\nq\n\n3. c\n\np\n\n3. d\n"),
        ("p\n\n1. a\n2. b\n\nq\n\n3. c\n4. d\n\nz\n", 1..<5, 7, "p\n\n3. d\n\nz\n\n1. a\n2. b\n\nq\n\n3. c\n"),
        ("p\n\nq\n\n- c\n- d\n", 1..<3, 0, "q\n\n- c\n\np\n\n- d\n"),
        ("- a\n\n  q\n\n  1. c\n  2. d\n- e\n", 1..<3, 0, "q\n\n1. c\n\n- a\n\n  1. d\n- e\n")
    ])
    func aUnitTakingAnotherListsFirstItemsTakesThemApart(_ markdown: String, _ range: Range<Int>, _ slot: Int, _ expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.move(document.moveUnit(covering: range), to: slot, in: [])
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    /// A unit starting at the empty paragraph Return twice leaves mid-list, which the list runs on past, moves the list's
    /// items after it as that list's: down past the list's end, they leave it for a list of their own rather than stay
    /// its items in two places; up, they step past the item before, in the list. (The empty paragraph writes blank lines.)
    @Test(arguments: [false, true])
    func aUnitStartingAtABlankMidListMovesItsItemsAsItsOwn(down: Bool) throws {
        var document = MarkdownParser.parse(SourceBuffer(down ? "1. a\n2. b\n\nz\n" : "z\n\n1. a\n2. b\n"))
        let first = down ? 0 : 1
        _ = document.split(at: DocumentPosition(index: first, offset: 1))
        _ = document.exitContainer(at: first + 1)
        let unit = document.moveUnit(covering: (first + 1)..<(first + 3))
        let step = try #require(document.step(unit, down: down))
        document.move(unit, to: step.slot, in: step.parent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == (down ? "1. a\n\nz\n\n\n\n1. b\n" : "z\n\n\n\n1. b\n2. a\n"))
        #expect(!serialized.isReparsed)
    }
}
