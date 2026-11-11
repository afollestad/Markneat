import Foundation
import Testing

@testable import MarkneatKit

struct MarkdownSerializerTests {
    @Test(arguments: Fixtures.all)
    func untouchedDocumentsWriteBackByteForByte(_ fixture: Fixtures.Document) {
        let serialized = MarkdownSerializer.serialize(MarkdownParser.parse(fixture.source))
        #expect(serialized.bytes == fixture.source.bytes)
    }

    /// Every leaf edited but keeping its origins: the result reads back as the same document.
    @Test(arguments: Fixtures.all)
    func editedLeavesWithOriginsReadBack(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let serialized = MarkdownSerializer.serialize(editingEveryLeaf(document, keepingOrigins: true))
        #expect(serialized.unverified.isEmpty, "\(fixture.name)")
        #expect(DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == DocumentSignature(document), "\(fixture.name)")
    }

    /// Every leaf regenerated from its content alone: escaping and delimiters read back as the same document.
    @Test(arguments: Fixtures.all)
    func regeneratedLeavesReadBack(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(fixture.source)
        let serialized = MarkdownSerializer.serialize(editingEveryLeaf(document, keepingOrigins: false))
        #expect(serialized.unverified.isEmpty, "\(fixture.name)")
        #expect(DocumentSignature(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes))) == DocumentSignature(document), "\(fixture.name)")
    }

    @Test
    func rebasedDocumentIsCleanAndReproducesItsBytes() {
        let document = editingEveryLeaf(MarkdownParser.parse(SourceBuffer("# Title\n\n> quote *here*\n\n- a\n- b\n")), keepingOrigins: false)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.document.leaves.allSatisfy { !$0.isDirty })
        #expect(MarkdownSerializer.serialize(serialized.document).bytes == serialized.bytes)
        #expect(Array(serialized.document.leaves).map(\.id) == Array(document.leaves).map(\.id))
    }

    @Test
    func newHardBreaksAreBackslashesAndExistingOnesKeepTheirForm() {
        let inline = InlineContent(text: "one\u{2028}two\u{2028}three", spans: [
            InlineSpan(3..<4, .hardBreak(.backslash)),
            InlineSpan(7..<8, .hardBreak(.spaces))
        ])
        #expect(LeafRenderer.lines(kind: .paragraph, content: .inline(inline), safe: false) == ["one\\", "two  ", "three"])
        // A break ending a paragraph isn't one; writing it would show a stray backslash.
        let trailing = InlineContent(text: "end\u{2028}", spans: [InlineSpan(3..<4, .hardBreak(.backslash))])
        #expect(LeafRenderer.lines(kind: .paragraph, content: .inline(trailing), safe: false) == ["end"])
    }

    @Test
    func emptySetextHeadingsAreWrittenAsATX() {
        #expect(LeafRenderer.lines(kind: .heading(level: 2, style: .setext), content: .inline(.empty), safe: false) == ["##"])
    }

    @Test
    func newTextIsEscapedOnlyWhereItWouldBeSyntax() {
        let text = "1. snake_case *stars* [x] & a&amp; #tag"
        let lines = LeafRenderer.lines(kind: .paragraph, content: .inline(InlineContent(text: text)), safe: false)
        #expect(lines == ["1\\. snake_case \\*stars\\* \\[x\\] & a\\&amp; #tag"])
    }

    @Test
    func overlappingStylesReadBackThroughTheSafeFallback() {
        let inline = InlineContent(text: "abcdef", spans: [InlineSpan(0..<4, .strong(.asterisk)), InlineSpan(2..<6, .emphasis(.asterisk))])
        // Re-nested delimiters run together (`***` then `*`), which the verifier catches.
        #expect(InlineSerializer(content: inline, context: .paragraph, safe: false).markdown() == "**ab*cd****ef*")
        var document = MarkdownParser.parse(SourceBuffer("x\n"))
        document.leaves[0].body = .edited(EditedBody(content: .inline(inline)))
        let serialized = MarkdownSerializer.serialize(document)
        #expect(serialized.unverified.isEmpty)
        #expect(String(utf8: serialized.bytes) == "<strong>ab<em>cd</em></strong><em>ef</em>\n")
    }

    @Test
    func insertedOrderedItemsRenumberOnlyTheItemsAfterThem() throws {
        var document = MarkdownParser.parse(SourceBuffer("1. one\n2. two\n3. three\n\n1) a\n1) b\n"))
        let first = try #require(document.leaves.first?.containers.listItem)
        let item = first.nextSibling(itemID: document.makeIdentifier(), task: nil)
        document.insert([(.paragraph, .inline(InlineContent(text: "inserted")))], at: 1, containers: ContainerPath([.listItem(item)]))
        let written = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(written == "1. one\n2. inserted\n3. two\n4. three\n\n1) a\n1) b\n")
    }

    @Test
    func movedLeavesKeepTheirTextUnderNewPrefixes() throws {
        var document = MarkdownParser.parse(SourceBuffer("Para *one*\nline two\n\n> quoted\n"))
        let quote = try #require(document.leaves.last?.containers)
        var moved = document.leaves[0]
        moved.body = .moved(try #require({ if case .source(let range) = moved.body { return range }; return nil }()), prefixedFor: moved.containers)
        moved.containers = quote
        document.leaves[0] = moved
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "> Para *one*\n> line two\n\n> quoted\n")
    }

    @Test
    func newLeavesGetBlankLinesExceptInTightListsAndTables() throws {
        var document = MarkdownParser.parse(SourceBuffer("- a\n- b\n\nPara\n"))
        let item = try #require(document.leaves[1].containers.listItem)
        let newItem = item.nextSibling(itemID: document.makeIdentifier(), task: false)
        document.leaves.insert(newParagraph("c", in: ContainerPath([.listItem(newItem)]), document: &document), at: 2)
        let divider = Leaf(
            id: document.makeBlockID(),
            kind: .thematicBreak,
            containers: .root,
            trivia: .automatic,
            body: .edited(EditedBody(content: .none)),
            summary: .zero
        )
        document.leaves.append(divider)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes) == "- a\n- b\n- [ ] c\n\nPara\n\n---\n")
    }

    private func newParagraph(_ text: String, in containers: ContainerPath, document: inout MarkdownDocument) -> Leaf {
        Leaf(
            id: document.makeBlockID(),
            kind: .paragraph,
            containers: containers,
            trivia: .automatic,
            body: .edited(EditedBody(content: .inline(InlineContent(text: text)))),
            summary: .zero
        )
    }

    private func editingEveryLeaf(_ document: MarkdownDocument, keepingOrigins: Bool) -> MarkdownDocument {
        var edited = document
        edited.leaves = PersistentBTree(document.leaves.map { leaf in
            var content = LeafContentReader.content(of: leaf, in: document)
            if !keepingOrigins {
                content = content.withoutOrigins
            }
            var copy = leaf
            copy.body = .edited(EditedBody(content: content))
            return copy
        })
        return edited
    }
}

/// A document's structure and content, independent of how its Markdown was written (`BlockSignature`).
struct DocumentSignature: Equatable, CustomStringConvertible {
    let leaves: [String]

    init(_ document: MarkdownDocument) {
        leaves = BlockSignature.sequence(document.leaves.map { leaf in
            BlockSignature.Block(kind: leaf.kind, containers: leaf.containers, content: LeafContentReader.content(of: leaf, in: document))
        }).map(\.description)
    }

    var description: String { leaves.joined(separator: "\n") }
}

extension LeafContent {
    /// The same content with no origins, so serializing it generates every run.
    var withoutOrigins: LeafContent {
        switch self {
        case .inline(var inline):
            inline.origins = []
            return .inline(inline)
        case .cells(let cells):
            return .cells(cells.map { cell in
                var cell = cell
                cell.origins = []
                return cell
            })
        case .text, .none:
            return self
        }
    }
}
