import Foundation
import Testing

@testable import MarkneatKit

/// Saves around code a block now runs into, and the save check's reach: models a file can't hold, wherever their parts
/// are, read back as what the file says.
extension DocumentEditTests {
    /// An item's marker on the line before isn't written again, and the info string keeps its bytes.
    @Test
    func anOpenFenceGetsItsClosingFenceAsWritten() {
        var marker = MarkdownParser.parse(SourceBuffer("-\n  ```\n  code\n- b\n"))
        _ = marker.insertParagraph(after: 0)
        let markerSaved = MarkdownSerializer.serialize(marker)
        #expect(String(utf8: markerSaved.bytes).hasPrefix("-\n  ```\n  code\n  ```\n"))
        #expect(!markerSaved.isReparsed)

        var info = MarkdownParser.parse(SourceBuffer("~~~ a\\\\*b\ncode\n"))
        info.duplicate(0..<1)
        let infoSaved = MarkdownSerializer.serialize(info)
        #expect(String(utf8: infoSaved.bytes).hasPrefix("~~~ a\\\\*b\ncode\n~~~\n"))
        #expect(!infoSaved.isReparsed)
    }

    /// The fence would take in an empty paragraph's blank lines after it, or a block put in its item.
    @Test
    func blankLinesAndBlocksAfterAnOpenFenceStayApartFromIt() {
        var blank = MarkdownParser.parse(SourceBuffer("- ```\n  code\n-\n- c\n"))
        _ = blank.exitContainer(at: 1)
        let blankSaved = MarkdownSerializer.serialize(blank)
        #expect(!blankSaved.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: blankSaved.bytes)).content(at: 0) == .text("code"))

        // A block indented into the fence's item, though it keeps the separator it had after the fence.
        var indented = MarkdownParser.parse(SourceBuffer("- ```\n  a\n- c\n"))
        let indentedItem = indented.indentItem(at: 1)
        #expect(indentedItem)
        let indentedSaved = MarkdownSerializer.serialize(indented)
        #expect(String(utf8: indentedSaved.bytes) == "- ```\n  a\n  ```\n  - c\n")
        #expect(!indentedSaved.isReparsed)

        var moved = MarkdownParser.parse(SourceBuffer("p\n\n- ```\n  a\n- c\n"))
        moved.insert([(.paragraph, .inline(InlineContent(text: "x")))], at: 0, containers: .root)
        moved.insert([(.paragraph, .inline(InlineContent(text: "y")))], at: 3, containers: moved.leaves[2].containers)
        let movedSaved = MarkdownSerializer.serialize(moved)
        #expect(!movedSaved.isReparsed)
    }

    @Test(arguments: [
        "- ```\n  code\n- b\n\n\n", "- ```\n  code\n- b\n\n", "- ```\n  code\n- b\n   ", "- ```\n  code\n- b\n\n- c\n",
        "> ```\n> code\n\n> b\n>\n>\n"
    ])
    func anOpenFenceStaysApartFromBlankLinesAfterIt(source: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        document.delete(1..<2)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: saved.bytes)).content(at: 0) == .text("code"))
    }

    /// Though nothing else around the code is rewritten, a fence that doesn't close it (a model whose fence is shorter
    /// than its bytes') is caught, the blank line after it read as more code.
    @Test
    func aClosingFenceAddedIsChecked() {
        var document = MarkdownParser.parse(SourceBuffer("- ````\n  code\n- b\n"))
        var code = document.leaves[0]
        code.kind = .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: ""))
        document.leaves[0] = code
        var next = document.leaves[1]
        next.trivia = .literal(Array("\n".utf8))
        document.leaves[1] = next
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes) == "- ````\n  code\n  ```\n\n- b\n")
        #expect(saved.isReparsed)
    }

    /// It writes nothing: the list runs on past it, its numbers too.
    @Test
    func anEmptyParagraphASaveKeptLeavesItsListWhole() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        var saved = MarkdownSerializer.serialize(document).document
        #expect(saved.writesNothing(at: 1))
        #expect(Self.lists(of: saved) == Self.lists(of: document))
        _ = saved.replaceText(in: 0..<0, ofLeaf: 3, with: "z")
        let again = MarkdownSerializer.serialize(saved)
        #expect(!again.isReparsed)
        #expect(Self.lists(of: saved) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: again.bytes))))
    }

    /// An edited neighbor's separator is written afresh: an item's marker line opening a quote becomes a blank line.
    @Test
    func anOpenFenceStaysApartFromItsOldNeighbor() {
        var edited = MarkdownParser.parse(SourceBuffer("- ```\n  code\n- >\n  > b\n"))
        _ = edited.replaceText(in: 0..<0, ofLeaf: 1, with: "z")
        let editedSaved = MarkdownSerializer.serialize(edited)
        #expect(!editedSaved.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: editedSaved.bytes)).content(at: 0) == .text("code"))

        var quoted = MarkdownParser.parse(SourceBuffer("> ```\n> a\n\nb\n"))
        quoted.setContainers(at: 1, quoted.leaves[0].containers)
        let quotedSaved = MarkdownSerializer.serialize(quoted)
        #expect(!quotedSaved.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: quotedSaved.bytes)).leaves.count == 2)

        var unquoted = MarkdownParser.parse(SourceBuffer("> ```\n> code\n\nafter\n"))
        unquoted.setContainers(at: 0, .root)
        let unquotedSaved = MarkdownSerializer.serialize(unquoted)
        #expect(!unquotedSaved.isReparsed)
        #expect(MarkdownParser.parse(SourceBuffer(bytes: unquotedSaved.bytes)).leaves.count == 2)
    }

    @Test
    func anOpenFenceStaysApartFromABlockWrittenAsBlankLines() {
        var emptied = MarkdownParser.parse(SourceBuffer("- x\n  ```\n  code\n\npara\n\n- b\n"))
        _ = emptied.replaceText(in: 0..<4, ofLeaf: 2, with: "")
        var spaces = MarkdownParser.parse(SourceBuffer("- ```\n  code\npara\n\nafter\n"))
        _ = spaces.replaceText(in: 0..<4, ofLeaf: 1, with: String(repeating: " ", count: 65))
        var left = MarkdownParser.parse(SourceBuffer("- a\n  - x\n    ```\n    code\n  - b\n"))
        if let new = left.split(at: DocumentPosition(index: 1, offset: 1)) {
            _ = left.exitContainer(at: new)
        }
        for document in [emptied, left, spaces] {
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            #expect(!saved.isReparsed)
            // The code reads back as the model has it: none of the blank lines after it taken in.
            let code = { (document: MarkdownDocument) in
                document.leaves.indices.map(document.content(at:)).filter { if case .text = $0 { true } else { false } }
            }
            #expect(code(reread) == code(document))
        }
    }

    /// The fresh separator's blank line would read as more code.
    @Test
    func anOpenFenceStaysApartFromABlockAFreshSeparatorParts() {
        var outdented = MarkdownParser.parse(SourceBuffer("- ```\n  a\n\n- b\n"))
        _ = outdented.outdentItem(at: 1)
        var duplicated = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n\n   ```\n   open\n"))
        duplicated.duplicate(1..<2)
        var copied = MarkdownParser.parse(SourceBuffer("- a\n\n  ```\n  b\n\n- c\n"))
        copied.duplicate(0..<1)
        #expect(String(utf8: MarkdownSerializer.serialize(outdented).bytes) == "- ```\n  a\n\n  ```\n\nb\n")
        for document in [outdented, duplicated, copied] {
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            #expect(!saved.isReparsed)
            let code = { (document: MarkdownDocument) in
                document.leaves.indices.map(document.content(at:)).filter { if case .text = $0 { true } else { false } }
            }
            #expect(code(reread) == code(document))
        }
    }

    /// The whole-file walk watches nothing here: the edit only typed, and the identity changed on a leaf kept as the
    /// file had it.
    @Test(arguments: [Reidentified.listAgain, .itemAgain, .itemAfterSibling, .quoteAgain, .newList])
    func theWindowCatchesContainersTheModelHasOtherwise(change: Reidentified) {
        var document = MarkdownParser.parse(SourceBuffer(change.source))
        let changed = document.leaves.count - 1
        _ = document.replaceText(in: 0..<1, ofLeaf: changed - 1, with: "y")
        var leaf = document.leaves[changed]
        switch (change, document.leaves[0].containers.frames.first, leaf.containers.frames.first) {
        case (.listAgain, .listItem(let earlier), .listItem(let later)):
            leaf.containers = ContainerPath([.listItem(later.relisted(earlier.listID, start: nil))])
        case (.newList, _, .listItem(let later)):
            leaf.containers = ContainerPath([.listItem(later.relisted(document.makeIdentifier(), start: nil))])
        default:
            leaf.containers = document.leaves[0].containers
        }
        document.leaves[changed] = leaf
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// How the last leaf is relabeled: into the list a block parts it from, into the item or quote before that block,
    /// into the first item past a sibling, or into a list of its own right after its old one.
    enum Reidentified: Sendable {
        case listAgain
        case itemAgain
        case itemAfterSibling
        case quoteAgain
        case newList

        var source: String {
            switch self {
            case .listAgain, .itemAgain: "- a\n\nx\n\n- b\n"
            case .itemAfterSibling: "- a\n- c\n- b\n"
            case .quoteAgain: "> a\n\nx\n\n> b\n"
            case .newList: "- a\n- b\n"
            }
        }
    }

    /// One with its identity under the next item opens it again, even right after it.
    @Test
    func aNestedListClosesWithItsParentItem() {
        let document = MarkdownParser.parse(SourceBuffer("- a\n  - n\n- b\n  - m\n"))
        let (nested, later) = (document.leaves[1].containers, document.leaves[3].containers)
        guard case .listItem(let earlier) = nested.frames.last, case .listItem(let item) = later.frames.last else {
            Issue.record("No items")
            return
        }
        var tracker = ReopenTracker([earlier.listID])
        let opens = tracker.reopens(nested, after: nil)
        let reopens = tracker.reopens(ContainerPath(later.frames.dropLast() + [.listItem(item.relisted(earlier.listID, start: nil))]), after: nested)
        #expect(!opens && reopens)
    }

    /// A leaf given another's containers, or its innermost item moved into the other's innermost list (`listOnly`).
    struct ContainerMove: Sendable, CustomStringConvertible {
        let source: String
        let leaf: Int
        let like: Int
        let listOnly: Bool

        var description: String {
            "\(listOnly ? "list" : "containers") of \(like) for \(leaf) in \(source.debugDescription)"
        }
    }

    /// An edit near an open fence, made through `DocumentEdit`.
    enum FenceEdit: Sendable, CustomStringConvertible {
        case none
        case type(String, atStartOf: Int)
        case empty(leaf: Int, length: Int)
        case split(leaf: Int)
        case delete(Range<Int>)

        var description: String {
            switch self {
            case .none: "nothing"
            case let .type(text, leaf): "type \(text) at the start of \(leaf)"
            case let .empty(leaf, _): "empty \(leaf)"
            case .split(let leaf): "Return at the start of \(leaf)"
            case .delete(let range): "delete \(range)"
            }
        }

        func apply(to document: inout MarkdownDocument) {
            switch self {
            case .none:
                break
            case let .type(text, leaf):
                _ = document.replaceText(in: 0..<0, ofLeaf: leaf, with: text)
            case let .empty(leaf, length):
                _ = document.replaceText(in: 0..<length, ofLeaf: leaf, with: "")
            case .split(let leaf):
                _ = document.split(at: DocumentPosition(index: leaf, offset: 0))
            case .delete(let range):
                document.delete(range)
            }
        }
    }

    @Test(arguments: [
        ("- ```\n  code\n\nafter\n", FenceEdit.type("z", atStartOf: 1), "- ```\n  code\n\nzafter\n"),
        ("- ```\n  code\n-\n  para\n", .type("z", atStartOf: 1), "- ```\n  code\n-\n  zpara\n"),
        ("1. ```\n   code\n2.\n   para\n", .type("z", atStartOf: 1), "1. ```\n   code\n2.\n   zpara\n"),
        ("- ```\n  code\n-\n  para\n- c\n", .delete(2..<3), "- ```\n  code\n-\n  para\n"),
        ("- ```\n  code\n- b\n- c\n", .delete(1..<2), "- ```\n  code\n- c\n"),
        // An item renumbered moves nothing: its code's neighbor, renumbered too, writes what it did.
        ("1. x\n2. ```\n   code\n3. b\n", .delete(0..<1), "1. ```\n   code\n2. b\n"),
        // A quote's end closes its fence, blank lines and all, wherever the quote is.
        ("> ```\n> code\n\nmid\n\nafter\n", .delete(1..<2), "> ```\n> code\n\nafter\n"),
        ("> - ```\n>   code\n\nmid\n\nafter\n", .delete(1..<2), "> - ```\n>   code\n\nafter\n"),
        ("- > ```\n  > code\n\n  mid\n\n  after\n", .delete(1..<2), "- > ```\n  > code\n\n  after\n"),
        ("> ```\n> code\n\npara\n\n\n", .delete(1..<2), "> ```\n> code\n\n\n"),
        ("> ```\n> code\n\npara\n\nend\n", .empty(leaf: 1, length: 4), "> ```\n> code\n\n\n\nend\n"),
        // A block opening an item or quote writes its marker, which ends the fence's item, even emptied.
        ("- ```\n  code\n- b\n", .split(leaf: 1), "- ```\n  code\n-\n- b\n"),
        ("- ```\n  code\n\n> q\n", .empty(leaf: 1, length: 1), "- ```\n  code\n\n>\n"),
        // A paragraph of `<br>`s, or an entity for a space, kept from the file is text, not blank lines.
        ("- ```\n  code\n\n<br><br>\n", .none, "- ```\n  code\n\n<br><br>\n"),
        ("- ```\n  code\n\n&#32;\n", .none, "- ```\n  code\n\n&#32;\n"),
        ("> - ```\n>   code\n>\n> &#9;\n", .none, "> - ```\n>   code\n>\n> &#9;\n"),
        // A line ending at the file's end is no blank line.
        ("- ```\r\n  code\r\n- b\r\n", .delete(1..<2), "- ```\r\n  code\r\n")
    ])
    func anOpenFenceNothingRunsIntoKeepsItsBytes(source: String, edit: FenceEdit, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        edit.apply(to: &document)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test(arguments: [
        ContainerMove(source: "- a\n- b\n- c\n", leaf: 2, like: 0, listOnly: false),
        ContainerMove(source: "x\n\n- a\n- b\n- c\n", leaf: 3, like: 1, listOnly: false),
        ContainerMove(source: "- a\n- b\n- c\n- d\n", leaf: 3, like: 0, listOnly: false),
        ContainerMove(source: "- a\n\npara\n\n- b\n", leaf: 2, like: 0, listOnly: true),
        ContainerMove(source: "- a\n\npara\n\nmore\n\n- b\n", leaf: 3, like: 0, listOnly: true),
        // A nested list under an item of another list.
        ContainerMove(source: "- a\n  - n\n* b\n  - m\n", leaf: 3, like: 1, listOnly: true)
    ], [false, true])
    func theSaveCheckCatchesContainersOpenedAgainAnywhere(move: ContainerMove, typed: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(move.source))
        var frames = document.leaves[move.leaf].containers.frames
        guard case .listItem(let earlier) = document.leaves[move.like].containers.frames.last, case .listItem(let later) = frames.last else {
            Issue.record("No items")
            return
        }
        frames[frames.count - 1] = .listItem(later.relisted(earlier.listID, start: nil))
        if typed {
            _ = document.replaceText(in: 0..<0, ofLeaf: move.leaf, with: "x")
        }
        document.setContainers(at: move.leaf, move.listOnly ? ContainerPath(frames) : document.leaves[move.like].containers)
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// As no move leaves it: the check watches the containers of a block that no longer follows the one it did, though
    /// they're the ones it was written in.
    @Test
    func theSaveCheckCatchesABlockMovedPastOtherItemsInItsOwn() {
        let items = (0..<300).map { "- i\($0)\n" }.joined()
        var document = MarkdownParser.parse(SourceBuffer("- a\n\n  b\n" + items))
        let end = document.leaves.count
        document.move(1..<2, to: end, replacingFrames: 0, with: .root)
        #expect(document.leaves[end - 1].containers.frames.first?.id == document.leaves[0].containers.frames.first?.id)
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// As no edit leaves it: the check's windows around the block can't tell it from a new item, so the check watches a
    /// new block's containers too.
    @Test
    func theSaveCheckCatchesANewBlockOpeningAnItemAgainPastOtherItems() {
        let items = (0..<300).map { "- i\($0)\n" }.joined()
        var document = MarkdownParser.parse(SourceBuffer("- a\n" + items))
        let new = document.newLeaf(.paragraph, containers: document.leaves[0].containers, content: .inline(InlineContent(text: "b")))
        document.insertLeaves([new], at: document.leaves.count)
        #expect(MarkdownSerializer.serialize(document).isReparsed)
    }

    /// A no-break space, or a line break typed as text (`&#10;`), parts the list around it.
    @Test(arguments: ["\u{00A0}", "\n", "\r\n", "\u{2028}"])
    func aSpaceOrBreakTypedAsTextIsText(typed: String) {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 1))
        _ = document.exitContainer(at: 1)
        _ = document.replaceText(in: 0..<0, ofLeaf: 1, with: typed)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))))
    }

    @Test
    func anEditedParagraphOfBreaksWritesNothingBetweenItems() {
        var document = MarkdownParser.parse(SourceBuffer("- a\n\npara\n\n- b\n"))
        let breaks = InlineContent(text: "\u{2028}", spans: [InlineSpan(0..<1, .hardBreak(.html("<br>")))])
        document.replaceContent(at: 1, with: .inline(breaks))
        document.settleLists(around: 1)
        #expect(document.leaves[0].containers.listItem?.listID == document.leaves[2].containers.listItem?.listID)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(!serialized.isReparsed)
        let reread = MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))
        #expect(reread.leaves.count == 2 && reread.leaves[0].containers.listItem?.listID == reread.leaves[1].containers.listItem?.listID)
    }

    @Test
    func blankLinesAtTheEndStayWhenTheLastListIsRelabeled() {
        var document = MarkdownParser.parse(SourceBuffer("> - a\n>\n> para\n>\n> - b\n>\n>\n"))
        _ = document.replaceText(in: 0..<4, ofLeaf: 1, with: "")
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes).hasSuffix("> - b\n>\n>\n"))
        #expect(!serialized.isReparsed)
    }
}
