import Foundation
import Testing

@testable import MarkneatKit

extension MarkdownParserTests {
    @Test(arguments: [33, 100, 1_000])
    func aListNestedPastTheCapEndsInOneRawLeaf(depth: Int) {
        let lines = (0..<depth).map { String(repeating: " ", count: 2 * $0) + "- item \($0)\n" }
        let source = SourceBuffer(lines.joined())
        let document = MarkdownParser.parse(source)
        let leaves = Array(document.leaves)
        let cap = ContainerPath.maximumDepth
        #expect(leaves.map(\.containers.depth) == Array(1...cap) + [cap])
        #expect(leaves.last?.kind == .raw(.unsupported))
        let raw = document.content(at: leaves.count - 1).asText
        let rawLines = raw.split(separator: "\n")
        #expect(rawLines.first == "- item \(cap)")
        #expect(rawLines.count == depth - cap)
        #expect(Self.rebuiltSource(of: document) == source.bytes)
        #expect(MarkdownSerializer.serialize(document).bytes == source.bytes)
    }

    @Test
    func typingAroundADeepListSavesWithoutAReread() {
        let deep = (0..<100).map { String(repeating: " ", count: 2 * $0) + "- item \($0)\n" }.joined()
        let parsed = MarkdownParser.parse(SourceBuffer("Intro.\n\n" + deep + "\nAfter.\n"))
        for index in [0, 5, parsed.leaves.count - 1] {
            var document = parsed
            let typed = document.replaceText(in: 0..<0, ofLeaf: index, with: "x")
            #expect(typed)
            let saved = MarkdownSerializer.serialize(document)
            #expect(!saved.isReparsed, "leaf \(index)")
            #expect(saved.unverified.isEmpty, "leaf \(index)")
        }
    }

    /// cmark caps only the lists one line opens, never quotes.
    @Test(arguments: ["> ", "> - "])
    func oneLineNestedThousandsDeepEndsInOneRawLeaf(prefix: String) {
        let source = SourceBuffer(String(repeating: prefix, count: 5_000) + "x\n\nafter\n")
        let document = MarkdownParser.parse(source)
        let leaves = Array(document.leaves)
        #expect(leaves.map(\.kind) == [.raw(.unsupported), .paragraph])
        #expect(leaves.first?.containers.depth == ContainerPath.maximumDepth)
        #expect(Self.rebuiltSource(of: document) == source.bytes)
        #expect(MarkdownSerializer.serialize(document).bytes == source.bytes)
    }

    @Test(arguments: [200, 1_000, 10_000])
    func aWordInThousandsOfStylesEndsInOneRawLeaf(depth: Int) {
        let word = Self.styled("x", depth: depth)
        // A definition opening a paragraph or setext heading is split off it, as from a shallow one.
        let blocks = [
            ("[l]: /u\n", word),
            ("[l]: /u\n", "# " + word),
            ("[l]: /u\n", word + "\n==="),
            ("[l]: /u\n\n", "| a |\n|---|\n| \(word) |")
        ]
        for (lead, block) in blocks {
            let source = SourceBuffer(lead + block + "\n\n[x][l]\n")
            let document = MarkdownParser.parse(source)
            let leaves = Array(document.leaves)
            #expect(leaves.map(\.kind) == [.raw(.referenceDefinition), .raw(.unsupported), .paragraph], "\(block.prefix(8))")
            #expect(document.content(at: 1).asText == block)
            #expect(leaves[1].summary.displayLength == block.utf16.count)
            #expect(Self.rebuiltSource(of: document) == source.bytes)
            #expect(MarkdownSerializer.serialize(document).bytes == source.bytes)
            #expect(HTMLRenderer.html(of: document).contains("<a href=\"/u\">x</a>"))
        }
    }

    @Test
    func aWordInStylesUpToTheCapKeepsThem() {
        let cap = InlineParser.maximumDepth
        let deepest = Self.styled("x", depth: cap)
        let source = deepest + "\n\n" + Self.styled("x", depth: cap + 1) + "\n\n| a |\n|---|\n| \(deepest) |\n"
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.map(\.kind).prefix(2) == [.paragraph, .raw(.unsupported)])
        #expect(document.leaves.map(\.kind).dropFirst(2).allSatisfy { if case .tableRow = $0 { true } else { false } })
        #expect(document.content(at: 0).asText == "x")
    }

    @Test
    func aDeepParagraphANoteTakesInStaysTheNotes() {
        let document = MarkdownParser.parse(SourceBuffer("See[^1].\n\n[^1]: note\n\n    more\n" + Self.styled("x", depth: 200) + "\n"))
        #expect(document.leaves.map(\.kind) == [.paragraph, .raw(.footnoteDefinition)])
    }

    /// The edits that read typed text as Markdown (a code block made a paragraph) parse it alone.
    @Test
    func inlinesNestedPastTheCapReadAsWritten() {
        let text = Self.styled("x", depth: 200)
        let content = InlineParser.parse(Array(text.utf8), references: ReferenceTable())
        #expect(content.text == text)
        #expect(content.spans.map(\.style) == [.raw])
        #expect(InlineParser.displayText(Array(text.utf8), references: ReferenceTable()) == text)
        #expect(InlineParser.wordText(Array(text.utf8), references: ReferenceTable()).trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// A link to `word` in `depth - 1` strong runs, which cmark nests one a pair.
    static func styled(_ word: String, depth: Int) -> String {
        let delimiters = String(repeating: "**", count: depth - 1)
        return delimiters + "[\(word)](u)" + delimiters
    }

    /// Every leaf's trivia and source in order, then the epilogue; `nil` once a leaf holds edited content.
    static func rebuiltSource(of document: MarkdownDocument) -> [UInt8]? {
        var rebuilt: [UInt8] = []
        for leaf in document.leaves {
            rebuilt += document.bytes(of: leaf.trivia)
            guard case .source(let range) = leaf.body else {
                return nil
            }
            rebuilt += document.source.bytes[range]
        }
        return rebuilt + document.bytes(of: document.epilogue)
    }
}
