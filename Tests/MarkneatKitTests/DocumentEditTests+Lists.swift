import Foundation
import Testing

@testable import MarkneatKit

/// The list keys' edits: Tab and ⇧Tab, Backspace at an item's or quote's start, Return in an empty one, task boxes, the
/// numbers an ordered list shows, and the shortcuts typed at a paragraph's start.
extension DocumentEditTests {
    @Test(arguments: [
        ("- a\n- b\n", 1, "- a\n  - b\n"),
        ("- a\n  - x\n- b\n", 2, "- a\n  - x\n  - b\n"),
        ("1. a\n2. b\n3. c\n", 1, "1. a\n   1. b\n2. c\n"),
        ("- a\n- b\n  - c\n", 1, "- a\n  - b\n    - c\n")
    ])
    func indentingNestsTheItemInTheOneBefore(markdown: String, index: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.canIndentItem(at: index))
        let indented = document.indentItem(at: index)
        #expect(indented)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func aListsFirstItemDoesntIndent() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n- a\n- b\n"))
        #expect(!document.canIndentItem(at: 1))
        let indented = document.indentItem(at: 1)
        #expect(!indented)
        #expect(!document.canIndentItem(at: 0))
    }

    @Test(arguments: [ContainerPath.maximumDepth - 1, ContainerPath.maximumDepth])
    func indentingStopsAtTheParsesDepthCap(deepest: Int) {
        // `b`, then items nested in it down to `deepest`.
        let nested = (1..<deepest).map { String(repeating: " ", count: 2 * $0) + "- c\($0)\n" }
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n" + nested.joined()))
        #expect(document.leaves.last?.containers.depth == deepest)
        let indented = document.indentItem(at: 1)
        #expect(indented == (deepest < ContainerPath.maximumDepth))
        #expect(readsBack(document))
    }

    @Test(arguments: [
        ("- a\n  - b\n- c\n", 1, "- a\n- b\n- c\n"),
        ("- a\n  - b\n  - c\n", 1, "- a\n- b\n  - c\n"),
        ("- a\n  - x\n  - b\n  - c\n", 2, "- a\n  - x\n- b\n  - c\n"),
        ("1. a\n2. b\n3. c\n", 1, "1. a\n\nb\n\n3. c\n"),
        ("- a\n- b\n  - c\n- d\n", 1, "- a\n\nb\n\n- c\n- d\n"),
        ("> - a\n", 0, "> a\n")
    ])
    func outdentingLiftsTheItemALevel(markdown: String, index: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let outdented = document.outdentItem(at: index)
        #expect(outdented)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test(arguments: [
        ("- [ ] a\n", 0, "- a\n"),
        ("- a\n- b\n", 0, "a\n\n- b\n"),
        ("- p\n  - a\n    - c\n  - b\n", 1, "- p\n\n  a\n  - c\n  - b\n"),
        ("> a\n>\n> b\n", 0, "a\n\n> b\n")
    ])
    func backspaceAtTheStartRevertsTheItemOrQuote(markdown: String, index: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unwrapped = document.unwrapStart(at: index)
        #expect(unwrapped)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// Backspace joins it to the line before instead.
    @Test(arguments: [("- a\n- b\n", 1), ("- [ ] a\n- [ ] b\n", 1), ("- p\n  - x\n  - a\n", 2)])
    func backspaceAtAnItemAfterAnotherIsntAnUnwrap(markdown: String, index: Int) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let unwrapped = document.unwrapStart(at: index)
        #expect(!unwrapped)
    }

    @Test
    func backspaceInsideABlocksContainerIsntAnUnwrap() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  more\n"))
        let unwrapped = document.unwrapStart(at: 1)
        #expect(!unwrapped)
    }

    /// Mid-list, the empty paragraph it leaves has no Markdown, so the list reads as one until it's typed in.
    @Test
    func returnInAnEmptyItemLeavesTheList() throws {
        var document = MarkdownParser.parse(SourceBuffer("- a\n-\n- b\n"))
        let exited = document.exitContainer(at: 1)
        #expect(exited)
        #expect(document.leaves[1].containers.isEmpty)
        #expect(document.leaves[1].kind == .paragraph)
        #expect(readsBack(document))
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[2].containers.listItem?.listID)
        document.replaceContent(at: 1, with: .inline(InlineContent(text: "text")))
        document.settleLists(around: 1)
        #expect(written(document) == "- a\n\ntext\n\n- b\n")
        #expect(readsBack(document))
        let first = try #require(document.leaves[0].containers.listItem)
        let last = try #require(document.leaves[2].containers.listItem)
        #expect(first.listID != last.listID)
        // Nested, it goes up a level instead.
        var nested = MarkdownParser.parse(SourceBuffer("- a\n  - x\n  -\n"))
        let exitedNested = nested.exitContainer(at: 2)
        #expect(exitedNested)
        #expect(written(nested) == "- a\n  - x\n-\n")
        // Text isn't an empty item.
        let exitedText = nested.exitContainer(at: 0)
        #expect(!exitedText)
    }

    /// Past more empty paragraphs (Return pressed more than twice), typing in one still cuts the list.
    @Test
    func typingPastSeveralEmptyParagraphsCutsTheList() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n"))
        let blocks: [(kind: LeafKind, content: LeafContent)] = [(.paragraph, .inline(.empty)), (.paragraph, .inline(InlineContent(text: "x")))]
        document.insert(blocks, at: 1, containers: .root)
        document.settleLists(around: 2)
        #expect(document.leaves[0].containers.listItem?.listID != document.leaves[3].containers.listItem?.listID)
        #expect(written(document).hasSuffix("x\n\n2. b\n"))
        #expect(readsBack(document))
    }

    /// ⇧Tab on an empty item mid-list leaves the list one, as Return does: the empty paragraph has no Markdown.
    @Test
    func outdentingAnEmptyItemMidListKeepsTheListOne() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n- c\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        let outdented = document.outdentItem(at: 1)
        #expect(outdented)
        #expect(readsBack(document))
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[2].containers.listItem?.listID)
    }

    /// ⇧Tab on an item takes it out of its list, parting the items on either side into two lists, past the empty
    /// paragraph a second Return leaves before or after it, which parts nothing itself.
    @Test(arguments: [
        // Return twice after `a`: the empty paragraph sits before `b`.
        (DocumentPosition(index: 0, offset: 1), 2, "- a\n\n\n\nb\n\nb2\n\n- c\n"),
        // Return twice after `b2`: it sits after.
        (DocumentPosition(index: 2, offset: 2), 1, "- a\n\nb\n\nb2\n\n\n\n- c\n")
    ])
    func outdentingAnItemPartsItsListPastEmptyParagraphs(returnAt: DocumentPosition, outdented: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n\n  b2\n- c\n"))
        _ = document.split(at: returnAt)
        _ = document.exitContainer(at: returnAt.index + 1)
        let didOutdent = document.outdentItem(at: outdented)
        #expect(didOutdent)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
        #expect(document.leaves[0].containers.listItem?.listID != document.leaves[document.leaves.count - 1].containers.listItem?.listID)
    }

    /// ⇧Tab parts a list around an item holding only an empty quote (which writes its `>`), and lifting a nested item
    /// gives the rest of its list, now nested in it, a list of its own.
    @Test
    func outdentingAnItemLeavesNoListInTwoPlaces() {
        var quoted = MarkdownParser.parse(SourceBuffer("- a\n- >\n- c\n"))
        let didLeave = quoted.outdentItem(at: 1)
        #expect(didLeave)
        #expect(written(quoted) == "- a\n\n>\n\n- c\n")
        #expect(quoted.leaves[0].containers.listItem?.listID != quoted.leaves[2].containers.listItem?.listID)
        #expect(readsBack(quoted))

        var nested = MarkdownParser.parse(SourceBuffer("- a\n  - x\n  - b\n  - c\n- d\n"))
        let didLift = nested.outdentItem(at: 2)
        #expect(didLift)
        #expect(written(nested) == "- a\n  - x\n- b\n  - c\n- d\n")
        #expect(nested.leaves[1].containers.listItem?.listID != nested.leaves[3].containers.listItem?.listID)
        #expect(readsBack(nested))
    }

    /// Return three times in a list in a quote (an Obsidian callout) cuts the quote, and the list in it, in two.
    @Test
    func leavingAQuoteMidListCutsItsList() {
        var document = MarkdownParser.parse(SourceBuffer("> [!note] T\n> - a\n> - b\n"))
        _ = document.split(at: DocumentPosition(index: 1, offset: 1))
        _ = document.exitContainer(at: 2)
        let exited = document.exitContainer(at: 2)
        #expect(exited)
        #expect(document.leaves[2].containers.isEmpty)
        #expect(readsBack(document))
    }

    /// A block that writes nothing (the empty paragraphs Return leaves) doesn't part lists: a new item past them joins
    /// the list, text typed and deleted again cuts and joins it, and a block moved past them lands in it.
    @Test
    func blocksThatWriteNothingDontPartLists() {
        var typed = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        let returns: [(kind: LeafKind, content: LeafContent)] = [(.paragraph, .inline(.empty)), (.paragraph, .inline(InlineContent(text: "- x")))]
        typed.insert(returns, at: 2, containers: .root)
        typed.apply(.bullet(UInt8(ascii: "-")), length: 2, at: 3)
        #expect(typed.leaves[3].containers.listItem?.listID == typed.leaves[0].containers.listItem?.listID)
        #expect(readsBack(typed))

        var cleared = MarkdownParser.parse(SourceBuffer("- a\n- b\n- c\n"))
        _ = cleared.split(at: DocumentPosition(index: 0, offset: 1))
        _ = cleared.exitContainer(at: 1)
        cleared.replaceContent(at: 1, with: .inline(InlineContent(text: "x")))
        cleared.settleLists(around: 1)
        #expect(readsBack(cleared))
        cleared.replaceContent(at: 1, with: .inline(InlineContent(text: " ")))
        cleared.settleLists(around: 1)
        #expect(cleared.leaves[0].containers.listItem?.listID == cleared.leaves[2].containers.listItem?.listID)
        #expect(readsBack(cleared))

        var moved = MarkdownParser.parse(SourceBuffer("- a\n- b\n\nNext\n"))
        _ = moved.split(at: DocumentPosition(index: 1, offset: 1))
        _ = moved.exitContainer(at: 2)
        let unit = moved.moveUnit(at: 1)
        if let step = moved.step(unit, down: true) {
            moved.move(unit, to: step.slot, in: step.parent)
        }
        #expect(readsBack(moved))
    }

    /// A list cut or joined again takes every item from there on, past an empty paragraph an earlier Return left.
    @Test
    func cuttingAListReachesPastEarlierEmptyParagraphs() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n4. d\n"))
        _ = document.split(at: DocumentPosition(index: 2, offset: 1))
        _ = document.exitContainer(at: 3)
        let outdented = document.outdentItem(at: 1)
        #expect(outdented)
        #expect(readsBack(document))
        #expect(document.leaves[2].containers.listItem?.listID == document.leaves[4].containers.listItem?.listID)

        var quoted = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = quoted.split(at: DocumentPosition(index: 0, offset: 1))
        _ = quoted.exitContainer(at: 1)
        quoted.replaceContent(at: 1, with: .inline(InlineContent(text: "> ")))
        quoted.apply(.quote, length: 2, at: 1)
        #expect(readsBack(quoted))
        _ = quoted.unwrapStart(at: 1)
        #expect(quoted.leaves[0].containers.listItem?.listID == quoted.leaves[2].containers.listItem?.listID)
        #expect(readsBack(quoted))
    }

    /// Typing into the empty paragraph Return left mid-list cuts the list there, and the items after it go on showing the
    /// numbers they did, counted back past an earlier empty paragraph that writes nothing.
    @Test
    func aListCutPastAnEarlierEmptyParagraphKeepsItsNumbers() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n4. d\n"))
        // Return twice after `a`, then after `c`.
        for item in [0, 3] {
            _ = document.split(at: DocumentPosition(index: item, offset: 1))
            _ = document.exitContainer(at: item + 1)
        }
        let typed = document.replaceText(in: 0..<0, ofLeaf: 4, with: "x")
        #expect(typed)
        document.settleLists(around: 4)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("3. c\n\nx\n\n4. d\n"))
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    /// Past an emptied paragraph, Tab nests an item in the list the item before ends with; and an empty item of another
    /// kind of list, left by Return, leaves no cut behind it.
    @Test
    func listKeysLookPastEmptiedParagraphs() {
        var indented = MarkdownParser.parse(SourceBuffer("- a\n  - a1\n\n  more\n- b\n"))
        indented.replaceContent(at: 2, with: .inline(.empty))
        let didIndent = indented.indentItem(at: 3)
        #expect(didIndent)
        #expect(indented.leaves[3].containers.listItem?.listID == indented.leaves[1].containers.listItem?.listID)
        #expect(readsBack(indented))

        var exited = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = exited.split(at: DocumentPosition(index: 0, offset: 1))
        _ = exited.exitContainer(at: 1)
        // As typed: the text cuts the list, then the shortcut makes the item.
        exited.replaceContent(at: 1, with: .inline(InlineContent(text: "1. ")))
        exited.settleLists(around: 1)
        exited.apply(.ordered(number: 1, delimiter: UInt8(ascii: ".")), length: 3, at: 1)
        let didExit = exited.exitContainer(at: 1)
        #expect(didExit)
        #expect(exited.leaves[0].containers.listItem?.listID == exited.leaves[2].containers.listItem?.listID)
        #expect(readsBack(exited))
    }

    /// Backspace joining a block that stood between two lists makes them meet: they read as one, and become one.
    @Test
    func joiningTheBlockBetweenTwoListsJoinsThem() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\nx\n\n- b\n"))
        _ = document.mergeWithPrevious(at: 1)
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[1].containers.listItem?.listID)
        #expect(readsBack(document))
    }

    @Test
    func returnInAnEmptyQuoteParagraphLeavesTheQuote() {
        var document = MarkdownParser.parse(SourceBuffer("> a\n>\n> b\n"))
        let index = document.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(index == 1)
        let exited = document.exitContainer(at: 1)
        #expect(exited)
        #expect(document.leaves[1].containers.isEmpty)
        #expect(document.leaves[0].containers.frames.first?.id != document.leaves[2].containers.frames.first?.id)
        #expect(readsBack(document))
    }

    @Test
    func checkingATaskBoxRewritesItsMarker() {
        var document = MarkdownParser.parse(SourceBuffer("- [ ] a\n\n  more\n- [x] b\n"))
        document.setTask(true, ofItemAt: 0, around: 1)
        document.setTask(false, ofItemAt: 0, around: 2)
        #expect(written(document) == "- [x] a\n\n  more\n- [ ] b\n")
    }

    @Test
    func orderedListsShowNumbersCountingFromTheirStart() {
        let document = MarkdownParser.parse(SourceBuffer("3. a\n1. b\n   - x\n7. c\n"))
        #expect([0, 1, 3].map { document.shownNumber(ofItemAt: 0, around: $0) } == [3, 4, 5])
    }

    @Test(arguments: [
        ("# ", BlockShortcut.heading(level: 1)),
        ("###### ", .heading(level: 6)),
        ("> ", .quote),
        ("- ", .bullet(UInt8(ascii: "-"))),
        ("+ ", .bullet(UInt8(ascii: "+"))),
        ("12. ", .ordered(number: 12, delimiter: UInt8(ascii: "."))),
        ("1) ", .ordered(number: 1, delimiter: UInt8(ascii: ")"))),
        ("123456789. ", .ordered(number: 123_456_789, delimiter: UInt8(ascii: "."))),
        ("[ ] ", .task(bullet: nil, checked: false)),
        ("- [x] ", .task(bullet: UInt8(ascii: "-"), checked: true))
    ])
    func shortcutsMatchWhatTheyReadAs(text: String, shortcut: BlockShortcut) {
        #expect(BlockShortcut.matching(text) == shortcut)
        #expect(text.utf16.count <= BlockShortcut.longestLength)
    }

    @Test(arguments: ["####### ", "#", "-", "x ", "1.", "1234567890. ", "[y] ", "-- "])
    func otherTextIsNoShortcut(text: String) {
        #expect(BlockShortcut.matching(text) == nil)
    }

    @Test(arguments: [
        ("Intro\n\nx\n", "# Title", BlockShortcut.heading(level: 1), 2, "Intro\n\n# Title\n"),
        ("Intro\n\nx\n", "> Said", .quote, 2, "Intro\n\n> Said\n"),
        ("- a\n\nx\n", "- b", .bullet(UInt8(ascii: "-")), 2, "- a\n- b\n"),
        ("1. a\n\nx\n", "5. b", .ordered(number: 5, delimiter: UInt8(ascii: ".")), 3, "1. a\n2. b\n"),
        ("Intro\n\nx\n", "[ ] Do", .task(bullet: nil, checked: false), 4, "Intro\n\n- [ ] Do\n"),
        ("Intro\n\nx\n", "- ", .bullet(UInt8(ascii: "-")), 2, "Intro\n\n-\n"),
        ("Intro\n\nx\n| a |\n| - |\n", "1. b", .ordered(number: 1, delimiter: UInt8(ascii: ".")), 3, "Intro\n\n1. b\n\n| a |\n| - |\n")
    ])
    func shortcutsTurnTheParagraphIntoTheirBlock(markdown: String, typed: String, shortcut: BlockShortcut, length: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.replaceContent(at: 1, with: .inline(InlineContent(text: typed)))
        #expect(document.canApply(shortcut, length: length, at: 1))
        document.apply(shortcut, length: length, at: 1)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        // A new item beside a list that reads as one with it is one of its items.
        if case .bullet = shortcut, typed.count > 2 {
            #expect(document.leaves[0].containers.listItem?.listID == document.leaves[1].containers.listItem?.listID)
        }
    }

    @Test
    func aTaskBoxTypedInAnItemMakesItATask() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- x\n"))
        document.replaceContent(at: 1, with: .inline(InlineContent(text: "[x] done")))
        #expect(document.canApply(.task(bullet: nil, checked: true), length: 4, at: 1))
        // A bullet there would start a list inside the item.
        #expect(!document.canApply(.bullet(UInt8(ascii: "-")), length: 2, at: 1))
        document.apply(.task(bullet: nil, checked: true), length: 4, at: 1)
        #expect(written(document) == "- a\n- [x] done\n")
    }

    @Test
    func aStyledPrefixIsNoShortcut() {
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "# a", spans: [InlineSpan(0..<1, .strong(.asterisk))])))
        #expect(!document.canApply(.heading(level: 1), length: 2, at: 0))
        // Code holding the marker is its text, even when it goes on past it.
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "# a", spans: [InlineSpan(0..<3, .code(backticks: 1))])))
        #expect(!document.canApply(.heading(level: 1), length: 2, at: 0))
    }

    /// A marker typed at the start of a bold, italic, struck or underlined run takes its style, which goes on past it:
    /// still a shortcut, the run kept on the rest.
    @Test(arguments: [InlineStyle.strong(.asterisk), .emphasis(.underscore), .strikethrough(.tilde(count: 2)), .underline(tag: "u")])
    func aMarkerInARunGoingOnPastItIsAShortcut(_ style: InlineStyle) {
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.replaceContent(at: 0, with: .inline(InlineContent(text: "# Note: more", spans: [InlineSpan(0..<7, style)])))
        #expect(document.canApply(.heading(level: 1), length: 2, at: 0))
        document.apply(.heading(level: 1), length: 2, at: 0)
        #expect(document.leaves[0].kind == .heading(level: 1, style: .atx(closed: false)))
        #expect(document.content(at: 0) == .inline(InlineContent(text: "Note: more", spans: [InlineSpan(0..<5, style)])))
        #expect(readsBack(document))
    }

    /// Tab, ⇧Tab, Backspace at the start, and Return in every block of a document with every kind of container (emptied
    /// first, for Return): each result saves as Markdown that reads back as the model.
    @Test
    func everyListKeyReadsBack() {
        let base = MarkdownParser.parse(SourceBuffer(Self.containers))
        for index in 0..<base.leaves.count {
            var indented = base
            if indented.indentItem(at: index) {
                #expect(readsBack(indented), "indent \(index):\n\(written(indented))")
            }
            var outdented = base
            if outdented.outdentItem(at: index) {
                #expect(readsBack(outdented), "outdent \(index):\n\(written(outdented))")
            }
            var unwrapped = base
            if unwrapped.unwrapStart(at: index) {
                #expect(readsBack(unwrapped), "unwrap \(index):\n\(written(unwrapped))")
            }
            var exited = base
            if exited.leaves[index].kind == .paragraph {
                exited.replaceContent(at: index, with: .inline(.empty))
            }
            if exited.exitContainer(at: index) {
                #expect(readsBack(exited), "exit \(index):\n\(written(exited))")
            }
        }
    }
}
