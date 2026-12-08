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
