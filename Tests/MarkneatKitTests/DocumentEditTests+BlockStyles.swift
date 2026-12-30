import Foundation
import Testing

@testable import MarkneatKit

/// Format ▸ Block Style, the list and quote commands, and Insert ▸ (`BlockStyle`, `InsertCommand`).
extension DocumentEditTests {
    @Test(arguments: [
        ("- a\n  # h\n  ---\n- d\n", 1, "- a\n\n  h\n  ***\n- d\n"),
        ("- # h\n  ---\n- d\n", 0, "- h\n  ***\n- d\n"),
        ("- > # h\n  > ---\n- d\n", 0, "- > h\n  > ***\n- d\n"),
        ("- ```\n  h\n  ```\n  ---\n- d\n", 0, "- h\n  ***\n- d\n"),
        ("- # h\n  5. e\n- d\n", 0, "- h\n\n  5. e\n- d\n"),
        ("- # h\n  - - -\n- d\n", 0, "- h\n  - - -\n- d\n"),
        // Outside the paragraph's containers, `---` can't underline it.
        ("- > # h\n  ---\n- d\n", 0, "- > h\n  ---\n- d\n"),
        ("1. # h\n2. ---\n", 0, "1. h\n2. ---\n"),
        // Outside a tight item, a blank line parts them.
        (">## h\n>02. e\n", 0, ">h\n>\n>02. e\n")
    ])
    func aBlockTurnedParagraphKeepsTheBlockBelowIt(markdown: String, block: Int, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        document.changeKind(at: block, to: .paragraph)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func aHeadingsLevelChangedLeavesTheDividerBelowIt() {
        var document = MarkdownParser.parse(SourceBuffer("- # h\n  ---\n- d\n"))
        document.changeKind(at: 0, to: .heading(level: 2, style: .atx(closed: false)))
        #expect(written(document) == "- ## h\n  ---\n- d\n")
    }

    @Test(arguments: [
        ("# Title\n", BlockStyle.paragraph, 0..<1, "Title\n"),
        ("Some *text*\n", .heading(2), 0..<1, "## Some *text*\n"),
        ("### T\n", .heading(1), 0..<1, "# T\n"),
        // A heading is one line: its soft breaks become spaces, as they show, and a hard break is written `<br>`.
        ("a\nb\n", .heading(1), 0..<1, "# a b\n"),
        ("a\\\nb  \nc\n", .heading(1), 0..<1, "# a<br>b<br>c\n"),
        ("# T\n\nbody\n", .heading(2), 0..<2, "## T\n\n## body\n"),
        ("```\nx\n\ny\n```\n", .paragraph, 0..<1, "x\\\n\\\ny\n"),
        ("- a\n-\n", .heading(3), 1..<2, "- a\n- ###\n")
    ])
    func textStylesChangeTheBlocksKind(markdown: String, style: BlockStyle, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(!document.hasBlockStyle(style, in: range))
        #expect(document.canApply(style, to: range))
        #expect(document.apply(style, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(document.hasBlockStyle(style, in: range))
        // Neither is a toggle.
        #expect(!document.canApply(style, to: range))
    }

    /// A style passes over blocks it can't apply to, which neither keep it off the rest nor clear its check mark.
    @Test
    func stylesPassOverBlocksTheyDontApplyTo() {
        var document = MarkdownParser.parse(SourceBuffer("Intro\n\n---\n\n| a |\n| - |\n| 1 |\n"))
        let all = 0..<document.leaves.count
        #expect(document.hasBlockStyle(.paragraph, in: all))
        #expect(!document.canApply(.paragraph, to: all))
        #expect(!document.canApply(.heading(7), to: all))
        #expect(document.apply(.heading(1), to: all) == all)
        #expect(written(document) == "# Intro\n\n---\n\n| a |\n| - |\n| 1 |\n")
        let code = MarkdownParser.parse(SourceBuffer("```\nx\n```\n"))
        #expect(!code.canApply(.heading(1), to: 0..<1))
        #expect(!code.canApply(.bulletedList, to: 0..<1))
    }

    @Test(arguments: [
        ("a\n\n# b\n\nc\n", 0..<3, "```\na\nb\nc\n```\n", 0..<1),
        // One code block per run of blocks in the same containers.
        ("- a\n- b\n", 0..<2, "- ```\n  a\n  ```\n- ```\n  b\n  ```\n", 0..<2),
        // A fenced code block among them keeps its fence and info string.
        ("```swift\nlet x\n```\n\nmore\n", 0..<2, "```swift\nlet x\nmore\n```\n", 0..<1)
    ])
    func codeBlockStyleMergesEachRunOfBlocks(markdown: String, range: Range<Int>, expected: String, result: Range<Int>) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.apply(.codeBlock, to: range) == result)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func codeBlockStyleComesOffAsParagraphs() {
        var document = MarkdownParser.parse(SourceBuffer("```\na\nb\n```\n\n```\nc\n```\n"))
        #expect(document.hasBlockStyle(.codeBlock, in: 0..<2))
        #expect(document.apply(.codeBlock, to: 0..<2) == 0..<2)
        #expect(written(document) == "a\\\nb\n\nc\n")
        #expect(readsBack(document))
    }

    @Test(arguments: [
        ("a\n\nb\n", BlockStyle.bulletedList, 0..<2, "- a\n- b\n"),
        ("a\n\nb\n", .numberedList, 0..<2, "1. a\n2. b\n"),
        ("a\n\nb\n", .taskList, 0..<2, "- [ ] a\n- [ ] b\n"),
        // Bullets or numbers are the whole list's; a task box is the item's own.
        ("- a\n- b\n", .numberedList, 0..<1, "1. a\n2. b\n"),
        ("1. a\n2. b\n", .bulletedList, 1..<2, "- a\n- b\n"),
        ("- [ ] a\n- [ ] b\n", .bulletedList, 0..<1, "- a\n- [ ] b\n"),
        // A task box goes on a numbered item as on a bulleted one.
        ("1. a\n2. b\n", .taskList, 0..<1, "1. [ ] a\n2. b\n"),
        ("1. [ ] a\n2. b\n", .numberedList, 0..<1, "1. a\n2. b\n"),
        ("1. [ ] a\n2. b\n", .bulletedList, 0..<1, "- a\n- b\n"),
        // A new task item joins the list beside it, whatever its kind.
        ("1. a\n\nx\n", .taskList, 1..<2, "1. a\n2. [ ] x\n"),
        ("3) a\n\nx\n", .taskList, 1..<2, "3) a\n4) [ ] x\n"),
        // An item and a paragraph: the paragraph joins the item's list.
        ("- a\n\nx\n", .bulletedList, 0..<2, "- a\n- x\n"),
        ("Intro\n| a | b |\n| - | - |\n", .bulletedList, 0..<1, "- Intro\n\n| a | b |\n| - | - |\n"),
        ("> Intro\n> | a | b |\n> | - | - |\n", .bulletedList, 0..<1, "> - Intro\n>\n> | a | b |\n> | - | - |\n")
    ])
    func listStylesMakeOrRestyleItems(markdown: String, style: BlockStyle, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.canApply(style, to: range))
        #expect(document.apply(style, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(document.hasBlockStyle(style, in: range))
        let lists = Set(document.leaves.compactMap { $0.containers.listItem?.listID })
        #expect(lists.count == 1)
    }

    /// Each selected item goes up a level, a nested one before its parent.
    @Test(arguments: [
        ("- a\n- b\n", BlockStyle.bulletedList, 0..<2, "a\n\nb\n"),
        ("- a\n  - b\n", .bulletedList, 0..<2, "a\n\n- b\n"),
        ("1. a\n2. b\n3. c\n", .numberedList, 1..<2, "1. a\n\nb\n\n3. c\n"),
        ("- [ ] a\n", .taskList, 0..<1, "a\n")
    ])
    func listStylesComeOffByOutdenting(markdown: String, style: BlockStyle, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.hasBlockStyle(style, in: range))
        #expect(document.apply(style, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// A restyled list becomes one with a list beside it that now reads as one with it; a new item of another kind of
    /// list starts its own.
    @Test
    func restyledListsJoinTheirNeighbors() {
        var joined = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n\n- c\n"))
        joined.apply(.numberedList, to: 2..<3)
        #expect(written(joined) == "1. a\n2. b\n3. c\n")
        #expect(readsBack(joined))
        #expect(joined.leaves[0].containers.listItem?.listID == joined.leaves[2].containers.listItem?.listID)

        var between = MarkdownParser.parse(SourceBuffer("- a\n\nx\n\n- b\n"))
        between.apply(.bulletedList, to: 1..<2)
        #expect(Set((0..<3).compactMap { between.leaves[$0].containers.listItem?.listID }).count == 1)
        #expect(readsBack(between))

        var apart = MarkdownParser.parse(SourceBuffer("- a\n\nx\n\n- b\n"))
        apart.apply(.numberedList, to: 1..<2)
        #expect(written(apart) == "- a\n\n1. x\n\n- b\n")
        #expect(Set((0..<3).compactMap { apart.leaves[$0].containers.listItem?.listID }).count == 3)
        #expect(readsBack(apart))
    }

    /// The empty paragraph Return leaves mid-list writes nothing, so the list runs on past it; made a block of its own, it
    /// cuts the list, unless it's the list's next item.
    @Test(arguments: [
        (BlockStyle.numberedList, true),
        (.quote, true),
        (.heading(1), true),
        (.bulletedList, false)
    ])
    func stylingAnEmptyParagraphMidListCutsTheList(style: BlockStyle, cuts: Bool) {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[2].containers.listItem?.listID)
        #expect(document.apply(style, to: 1..<2) == 1..<2)
        #expect(readsBack(document))
        #expect(staysContiguous(document))
        let first = document.leaves[0].containers.listItem?.listID
        #expect((first != document.leaves[2].containers.listItem?.listID) == cuts)
        #expect((first == document.leaves[1].containers.listItem?.listID) == !cuts)
        if case .heading = style {
            #expect(written(document) == "- a\n\n#\n\n- b\n")
        }
    }

    @Test
    func taskListsStayOutOfQuotes() {
        var quoted = MarkdownParser.parse(SourceBuffer("> a\n>\n> - b\n"))
        #expect(!quoted.canApply(.taskList, to: 0..<1))
        #expect(!quoted.canApply(.taskList, to: 1..<2))
        #expect(quoted.canApply(.numberedList, to: 1..<2))
        #expect(quoted.apply(.taskList, to: 0..<2) == nil)
        #expect(!quoted.canInsert(.taskList, at: 0))
        #expect(quoted.insert(.taskList, at: 0) == nil)
        // Nor does a quote go in a task item, where it could start the line its box is on.
        let tasks = MarkdownParser.parse(SourceBuffer("- [ ] a\n\nb\n"))
        #expect(!tasks.canApply(.quote, to: 0..<2))
        #expect(tasks.canApply(.quote, to: 1..<2))
    }

    @Test(arguments: [
        ("a\n\nb\n", 0..<2, "> a\n>\n> b\n", 1),
        // A list taken whole goes in one quote, as its items go together; part of one, its blocks are quoted in place.
        ("- a\n- b\n", 0..<2, "> - a\n> - b\n", 1),
        ("- a\n- b\n", 1..<2, "- a\n- > b\n", 1),
        ("a\n\n- b\n  - c\n\nd\n", 0..<4, "> a\n>\n> - b\n>   - c\n>\n> d\n", 1),
        ("- a\n  - b\n  - c\n", 1..<3, "- a\n  > - b\n  > - c\n", 1),
        // A list holding a quoted block is quoted in place, the block keeping its one quote.
        ("- a\n- > q\n", 0..<2, "- > a\n- > q\n", 2),
        // A block already in a quote keeps it.
        ("a\n\n> b\n", 0..<2, "> a\n\n> b\n", 2)
    ])
    func quoteStyleWrapsEachRunOfBlocks(markdown: String, range: Range<Int>, expected: String, quotes: Int) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.apply(.quote, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        let quoteIDs = Set(document.leaves.flatMap { $0.containers.frames.filter { $0.listItem == nil }.map(\.id) })
        #expect(quoteIDs.count == quotes)
    }

    @Test(arguments: [
        ("> a\n>\n> b\n", 0..<2, "a\n\nb\n"),
        ("> > a\n", 0..<1, "> a\n"),
        // What's left after the block is a quote of its own.
        ("> a\n>\n> b\n>\n> c\n", 1..<2, "> a\n\nb\n\n> c\n")
    ])
    func quoteStyleComesOffTheInnermostQuote(markdown: String, range: Range<Int>, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.hasBlockStyle(.quote, in: range))
        #expect(document.apply(.quote, to: range) == range)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(staysContiguous(document))
    }

    /// A blank line (an empty paragraph, which writes nothing) shows no quote of its own: between quoted blocks it goes in
    /// their quote, before them it stays out (a quote can't open on one), and alone it becomes an empty quote.
    @Test
    func quoteStyleTakesBlankLinesOnlyAfterABlock() {
        var document = MarkdownParser.parse(SourceBuffer("a\n\nb\n"))
        let blank: [(kind: LeafKind, content: LeafContent)] = [(.paragraph, .inline(.empty))]
        for index in [2, 1, 0] {
            document.insert(blank, at: index, containers: .root)
        }
        let all = 0..<document.leaves.count
        #expect(document.apply(.quote, to: all) == all)
        #expect(readsBack(document))
        #expect(document.hasBlockStyle(.quote, in: all))
        #expect(document.leaves[0].containers.isEmpty)
        #expect(Set((1..<5).map { document.leaves[$0].containers }).count == 1)
        // So it comes off again.
        #expect(document.apply(.quote, to: all) == all)
        #expect(readsBack(document))
        #expect(document.leaves.allSatisfy { $0.containers.isEmpty })

        var alone = MarkdownParser.parse(SourceBuffer("a\n"))
        let paragraph = alone.insertParagraph(after: 0)
        #expect(alone.apply(.quote, to: paragraph..<(paragraph + 1)) != nil)
        #expect(alone.leaves[paragraph].kind == .empty)
        #expect(written(alone) == "a\n\n>\n")
        #expect(readsBack(alone))
    }

    /// In an empty paragraph, the block takes its place; after one with text (or in a list item or quote), it goes right
    /// after it, in its containers.
    @Test(arguments: [
        (InsertCommand.divider, "Intro\n\n---\n", 2),
        (.codeBlock, "Intro\n\n```\n```\n", 1),
        (.taskList, "Intro\n\n- [ ] \n", 1),
        (.quote, "Intro\n\n>\n", 1)
    ])
    func insertsFillAnEmptyParagraphOrFollowTheBlock(command: InsertCommand, expected: String, caret: Int) {
        var after = MarkdownParser.parse(SourceBuffer("Intro\n"))
        #expect(after.canInsert(command, at: 0))
        #expect(after.insert(command, at: 0) == DocumentPosition(index: caret, offset: 0))
        #expect(written(after) == expected)
        #expect(readsBack(after))

        var empty = MarkdownParser.parse(SourceBuffer("Intro\n"))
        let paragraph = empty.insertParagraph(after: 0)
        #expect(empty.insert(command, at: paragraph) == DocumentPosition(index: caret, offset: 0))
        #expect(written(empty) == expected)
        #expect(readsBack(empty))
    }

    @Test(arguments: [InsertCommand.divider, .codeBlock, .taskList, .quote])
    func insertsGoInTheBlocksContainers(command: InsertCommand) throws {
        var item = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        let inserted = item.insert(command, at: 0)
        let caret = try #require(inserted)
        #expect(item.leaves[caret.index].containers.frames.first?.id == item.leaves[0].containers.frames.first?.id)
        #expect(readsBack(item))
        #expect(staysContiguous(item))

        var quote = MarkdownParser.parse(SourceBuffer("> a\n"))
        guard command != .taskList else {
            return
        }
        let insertedInQuote = quote.insert(command, at: 0)
        let quoted = try #require(insertedInQuote)
        #expect(quote.leaves[quoted.index].containers.frames.first == quote.leaves[0].containers.frames.first)
        #expect(readsBack(quote))
    }

    @Test
    func insertsInAnEmptyItemFillIt() {
        func emptyItem() -> MarkdownDocument {
            var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
            _ = document.split(at: DocumentPosition(index: 0, offset: 1))
            return document
        }
        var task = emptyItem()
        #expect(task.insert(.taskList, at: 1) == DocumentPosition(index: 1, offset: 0))
        #expect(written(task) == "- a\n- [ ] \n- b\n")
        #expect(readsBack(task))
        // An empty task item is already one.
        #expect(!task.canInsert(.taskList, at: 1))
        var code = emptyItem()
        #expect(code.insert(.codeBlock, at: 1) == DocumentPosition(index: 1, offset: 0))
        #expect(written(code) == "- a\n- ```\n  ```\n- b\n")
        #expect(readsBack(code))
        // An empty task item keeps its box on the marker's line, where cmark-gfm looks for it, with the quote under it.
        var quote = MarkdownParser.parse(SourceBuffer("- [ ] a\n- [ ] b\n"))
        _ = quote.split(at: DocumentPosition(index: 0, offset: 1))
        #expect(quote.insert(.quote, at: 1) == DocumentPosition(index: 1, offset: 0))
        #expect(written(quote) == "- [ ] a\n- [ ] \n  >\n- [ ] b\n")
        #expect(readsBack(quote))
    }

    /// A paragraph that shows only an anchor or a link with no text (`<a name="top"></a>`, `[](#top)`), as written, isn't
    /// empty, though it counts no words: an insert goes after it rather than replacing it.
    @Test(arguments: ["<a name=\"top\"></a>", "[](#top)"])
    func insertsKeepAParagraphShowingNoText(paragraph: String) {
        var document = MarkdownParser.parse(SourceBuffer("\(paragraph)\n\nText\n"))
        #expect(document.leaves[0].summary.displayLength == paragraph.utf16.count)
        #expect(document.leaves[0].summary.words == 0)
        #expect(document.insert(.divider, at: 0) != nil)
        #expect(written(document).hasPrefix("\(paragraph)\n"))
        #expect(document.leaves.count > 2)
    }

    /// The header writes a field or tag once it's entered (`editFrontMatter`), and a link is edited in its card.
    @Test
    func theEditorInsertsItsOwnFieldsTagsAndLinks() {
        var document = MarkdownParser.parse(SourceBuffer("Body\n"))
        for command in [InsertCommand.frontMatter, .tags, .link] {
            #expect(!document.canInsert(command, at: 0))
            #expect(document.insert(command, at: 0) == nil)
        }
        #expect(written(document) == "Body\n")
    }

    /// Every style on every block and pair of blocks, and every insert at every block, of a document with every kind of
    /// container: each result saves as Markdown that reads back as the model, with each quote and list in one piece.
    @Test
    func everyStyleAndInsertReadsBack() {
        let base = MarkdownParser.parse(SourceBuffer(Self.containers))
        let styles: [BlockStyle] = [.paragraph, .heading(1), .heading(2), .codeBlock, .bulletedList, .numberedList, .taskList, .quote]
        var ranges = (0..<base.leaves.count).flatMap { [$0..<($0 + 1), $0..<min($0 + 2, base.leaves.count)] }
        ranges.append(0..<base.leaves.count)
        for range in ranges {
            for style in styles {
                var document = base
                if document.apply(style, to: range) != nil {
                    #expect(readsBack(document) && staysContiguous(document), "\(style) \(range):\n\(written(document))")
                }
            }
        }
        for index in 0..<base.leaves.count {
            for command in InsertCommand.allCases {
                var document = base
                if document.insert(command, at: index) != nil {
                    #expect(readsBack(document) && staysContiguous(document), "\(command) \(index):\n\(written(document))")
                }
            }
        }
    }

    /// Whether each quote, item, and list is one run of the blocks that write something: Markdown reads one that other
    /// blocks part as two.
    private func staysContiguous(_ document: MarkdownDocument) -> Bool {
        var seen: Set<UInt64> = []
        var previous: Set<UInt64> = []
        for index in document.leaves.indices where !document.writesNothing(at: index) {
            let frames = document.leaves[index].containers.frames
            let ids = Set(frames.map(\.id) + frames.compactMap { $0.listItem?.listID })
            guard ids.subtracting(previous).isDisjoint(with: seen) else {
                return false
            }
            seen.formUnion(ids)
            previous = ids
        }
        return true
    }
}
