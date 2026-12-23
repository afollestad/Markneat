import Foundation
import Testing

@testable import MarkneatKit

@Suite(.serialized)
struct DocumentEditTests {
    @Test(arguments: [0, 3, 8, 13])
    func splitThenMergeRestoresTheParagraph(offset: Int) throws {
        var document = MarkdownParser.parse(SourceBuffer("Some **bold** text\n"))
        let original = InlineSignature(try #require(document.content(at: 0).inlineContent))
        let split = document.split(at: DocumentPosition(index: 0, offset: offset))
        let right = try #require(split)
        #expect(document.leaves.count == 2)
        let merged = document.mergeWithPrevious(at: right)
        let joined = try #require(merged)
        #expect(joined == DocumentPosition(index: 0, offset: offset))
        #expect(InlineSignature(try #require(document.content(at: 0).inlineContent)) == original)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "Some **bold** text\n")
    }

    @Test
    func splittingAListItemStartsTheNextItemAndTakesItsLaterBlocks() {
        var document = MarkdownParser.parse(SourceBuffer("- one two\n\n  more\n- three\n"))
        let split = document.split(at: DocumentPosition(index: 0, offset: 3))
        #expect(split == 1)
        #expect(written(document) == "- one\n-  two\n\n  more\n- three\n" || readsBack(document))
        #expect(document.leaves[1].containers.listItem?.itemID == document.leaves[2].containers.listItem?.itemID)
        #expect(document.leaves[0].containers.listItem?.itemID != document.leaves[1].containers.listItem?.itemID)
    }

    @Test
    func splittingAtAHeadingsEndAddsAParagraph() throws {
        var document = MarkdownParser.parse(SourceBuffer("# Title\n"))
        let split = document.split(at: DocumentPosition(index: 0, offset: 5))
        let index = try #require(split)
        #expect(document.leaves[index].kind == .paragraph)
        #expect(written(document) == "# Title\n")
    }

    @Test
    func deletingAcrossBlocksJoinsTheEndsInTheFirstBlocksKind() {
        var document = MarkdownParser.parse(SourceBuffer("# Heading one\n\nMiddle\n\n> quoted text\n"))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: 8), to: DocumentPosition(index: 2, offset: 7))
        #expect(caret == DocumentPosition(index: 0, offset: 8))
        #expect(written(document) == "# Heading text\n")
    }

    @Test
    func deletedItemsRenumberTheList() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n2. b\n3. c\n"))
        document.delete(1..<2)
        #expect(written(document) == "1. a\n2. c\n")
    }

    /// An item's blocks on both sides of its nested list, renumbered too, move together as its number loses a digit.
    @Test
    func renumberedItemsKeepTheirBlocksAroundNestedLists() {
        func item(_ number: Int, _ first: Int) -> String {
            let indent = String(repeating: " ", count: "\(number). ".count)
            return "\(number). item\n\n\(indent)\(first). x\n\(indent)\(first + 1). y\n\n\(indent)more\n"
        }
        let before = (1...12).map { item($0, 1) }.joined(separator: "\n")
        var document = MarkdownParser.parse(SourceBuffer(before))
        document.delete(0..<4)
        #expect(written(document) == (1...11).map { item($0, 1) }.joined(separator: "\n"))
        // The first nested item of the seventh item left.
        document.delete(25..<26)
        let expected = (1...11).map { $0 == 7 ? item($0, 1).replacingOccurrences(of: "   1. x\n   2. y", with: "   1. y") : item($0, 1) }
        #expect(written(document) == expected.joined(separator: "\n"))
    }

    @Test
    func movedBlocksJoinTheirNewContainers() throws {
        var document = MarkdownParser.parse(SourceBuffer("Moved *text*\n\n> quoted\n"))
        let quote = try #require(document.leaves.last?.containers)
        document.move(0..<1, to: 2, replacingFrames: 0, with: quote)
        #expect(written(document) == "> quoted\n\n> Moved *text*\n" || readsBack(document))
        #expect(document.leaves.allSatisfy { $0.containers.depth == 1 })
    }

    @Test
    func changingKindsConvertsContent() {
        var document = MarkdownParser.parse(SourceBuffer("Some *text*\n"))
        document.changeKind(at: 0, to: .heading(level: 2, style: .atx(closed: false)))
        #expect(written(document) == "## Some *text*\n")
        // Code keeps the styled text's Markdown, so nothing in it (a link's address, an image) is lost.
        document.changeKind(at: 0, to: .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: "")))
        #expect(written(document) == "```\nSome *text*\n```\n")
    }

    @Test
    func copiedNestedItemsBecomeATopLevelListWithTheirExactText() {
        let document = MarkdownParser.parse(SourceBuffer("- a\n  - b  *x*\n  - c\n- d\n"))
        let fragment = document.fragment(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: 2, offset: 1))
        #expect(String(utf8: fragment.markdown) == "- b  *x*\n- c\n")
    }

    @Test
    func copyingWithinOneBlockCopiesInlineText() {
        let document = MarkdownParser.parse(SourceBuffer("# A **bold** title\n"))
        let fragment = document.fragment(from: DocumentPosition(index: 0, offset: 2), to: DocumentPosition(index: 0, offset: 6))
        #expect(String(utf8: fragment.markdown) == "**bold**\n")
    }

    @Test
    func pastingBlocksSplitsTheTargetAndKeepsItsKindAtNonEmptyEdges() {
        var target = MarkdownParser.parse(SourceBuffer("Before after\n"))
        let source = MarkdownParser.parse(SourceBuffer("# Title\n\n- item\n\n```\ncode\n```\n"))
        let fragment = source.fragment(blocks: 0..<3)
        target.paste(fragment, at: DocumentPosition(index: 0, offset: 7))
        #expect(target.leaves.map(\.kind.name) == ["paragraph", "paragraph", "paragraph"])
        #expect(readsBack(target))
    }

    @Test
    func pastingIntoAListMakesPastedItemsItsItems() {
        var target = MarkdownParser.parse(SourceBuffer("- first\n- second\n"))
        let source = MarkdownParser.parse(SourceBuffer("Intro\n\n- x\n- y\n\nOutro\n"))
        target.paste(source.fragment(blocks: 0..<4), at: DocumentPosition(index: 0, offset: 5))
        let listIDs = Set(target.leaves.compactMap(\.containers.listItem?.listID))
        #expect(listIDs.count == 1)
        #expect(readsBack(target))
    }

    /// Every kind of block pasted into every kind of block, at its start, middle, and end: the result always saves
    /// as Markdown that reads back as what the model holds. An HTML block is the exception: it's raw text, and text
    /// pasted ahead of its tag makes it read back as whatever it became (which saving reports as `unverified`), so for
    /// it only the text has to be written.
    @Test(arguments: Self.samples.indices)
    func everyPastePairingReadsBack(targetIndex: Int) {
        let isRawTarget = Self.samples[targetIndex].name == "html block"
        for (pastedName, pastedMarkdown) in Self.samples {
            let source = MarkdownParser.parse(SourceBuffer(pastedMarkdown))
            let fragment = source.fragment(blocks: 0..<source.leaves.count)
            for wholeBlock in [true, false] {
                let pasted = wholeBlock ? source.fragment(blocks: 0..<1) : fragment
                let base = MarkdownParser.parse(SourceBuffer(Self.samples[targetIndex].markdown))
                let length = base.content(at: 0).length
                for offset in Set([0, length / 2, length]) {
                    var document = base
                    document.paste(pasted, at: DocumentPosition(index: 0, offset: offset))
                    if isRawTarget {
                        let serialized = MarkdownSerializer.serialize(document)
                        let written = String(utf8: serialized.bytes)
                        let rawTexts = (0..<document.leaves.count).compactMap { index -> String? in
                            guard document.leaves[index].kind == .htmlBlock, case .text(let text) = document.content(at: index) else {
                                return nil
                            }
                            return text
                        }
                        #expect(rawTexts.allSatisfy(written.contains), "\(pastedName) into html block at \(offset)")
                    } else {
                        #expect(readsBack(document), "\(pastedName) into \(Self.samples[targetIndex].name) at \(offset)")
                    }
                }
            }
        }
    }

    static let samples: [(name: String, markdown: String)] = [
        ("paragraph", "Plain *styled* text\n"),
        ("heading", "## A heading\n"),
        ("fenced code", "```swift\nlet x = 1\n```\n"),
        ("quote", "> Quoted **text**\n"),
        ("bullet item", "- Item text\n- Second\n"),
        ("ordered item", "3. Third\n4. Fourth\n"),
        ("task item", "- [x] Done task\n"),
        ("table", "| a | b |\n|---|--:|\n| 1 | 2 |\n"),
        ("divider", "***\n"),
        ("html block", "<div align=\"center\">\n  <b>hi</b>\n</div>\n"),
        ("empty item", "-\n")
    ]

    func written(_ document: MarkdownDocument) -> String {
        String(utf8: MarkdownSerializer.serialize(document).bytes)
    }

    /// Whether saving `document` writes Markdown that reads back as the same structure and content, and leaves a
    /// re-based document that still reads as `document` did (which the next save writes from). A bare link whose text
    /// no longer shows its address is written as its text reads (`InlineContent.settlingStaleAutolinks()`).
    func readsBack(_ document: MarkdownDocument) -> Bool {
        let serialized = MarkdownSerializer.serialize(document)
        var settled = document
        for index in 0..<document.leaves.count {
            let content = document.content(at: index)
            if case let written = content.settlingStaleAutolinks(), written != content {
                settled.replaceContent(at: index, with: written)
            }
        }
        let expected = DocumentSignature(settled)
        return serialized.unverified.isEmpty
            && DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == expected
            && DocumentSignature(serialized.document) == expected
    }
}

private extension LeafContent {
    var inlineContent: InlineContent? {
        if case .inline(let inline) = self {
            return inline
        }
        return nil
    }
}
