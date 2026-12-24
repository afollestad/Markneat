import Foundation
import Testing

@testable import MarkneatKit

/// A very long paragraph's content, parsed before the edit that needs it (`MarkdownDocument.readAhead(ofLeaf:)`) or by a
/// save's check, stands in for a parse only where it's what one would read.
extension MarkdownParserTests {
    @Test(arguments: Fixtures.all)
    func contentReadAheadIsWhatAParseReads(_ fixture: Fixtures.Document) async {
        var document = MarkdownParser.parse(fixture.source)
        document.parsedContent = ParsedContentCache(minimumBytes: 0)
        for (index, leaf) in document.leaves.enumerated() where document.wantsReadAhead(ofLeaf: index) {
            await document.readAhead(ofLeaf: index)
            #expect(document.keptContent(of: leaf) != nil, "\(fixture.name) leaf \(index)")
            #expect(Self.staleKeptContent(in: document).isEmpty, "\(fixture.name) leaf \(index)")
        }
    }

    /// The key after a save starts from what the save's check read, in the document the save gave.
    @Test(arguments: ["", "# ", "> ", "- ", "- [ ] ", "1. > - "])
    func aSaveKeepsTheContentOfAnEditedParagraph(_ prefix: String) throws {
        var document = MarkdownParser.parse(SourceBuffer("Before.\n\n" + prefix + Self.long + "\n\nAfter [a].\n\n[a]: /u\n"))
        for typed in ["x", "*y* "] {
            let replaced = document.replaceText(in: 5..<5, ofLeaf: 1, with: typed)
            #expect(replaced)
            let saved = MarkdownSerializer.serialize(document)
            #expect(!saved.isReparsed)
            document = saved.document
            let kept = try #require(document.keptContent(of: document.leaves[1]))
            #expect(kept.content == Self.withoutKept(document).content(at: 1))
            #expect(kept.summary == MarkdownDocument.summary(of: kept.content))
        }
        #expect(PlainTextProjection.text(of: document.content(at: 1)).hasPrefix("word *y* x"))
    }

    /// Return at the paragraph's end leaves one below it that no save writes.
    @Test
    func aSaveKeepsTheContentOfAParagraphBesideAnEmptyOne() {
        var document = MarkdownParser.parse(SourceBuffer("Before.\n\n" + Self.long + "\n\nAfter.\n"))
        document.split(at: DocumentPosition(index: 1, offset: document.content(at: 1).length))
        let replaced = document.replaceText(in: 5..<5, ofLeaf: 1, with: "x")
        #expect(replaced)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.count == 4)
        #expect(saved.document.keptContent(of: saved.document.leaves[1]) != nil)
    }

    /// An emptied paragraph is no block, and `[b]` left without its URL is one more: the paragraphs between are each a
    /// place off from the blocks they read back as.
    @Test
    func aSaveKeepsNoNeighborsContent() {
        var document = MarkdownParser.parse(SourceBuffer("Zed\n\nEmptied\n\nOne here\n\nTwo here\n\n[a]: /u\n[b]: /v\n"))
        document.parsedContent = ParsedContentCache(minimumBytes: 0)
        for (leaf, range, string) in [(1, 0..<7, ""), (2, 0..<0, "1"), (3, 0..<0, "2"), (4, 0..<15, "[a]: /u\n[b]")] {
            let replaced = document.replaceText(in: range, ofLeaf: leaf, with: string)
            #expect(replaced)
        }
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(Self.staleKeptContent(in: saved.document).isEmpty)
    }

    /// Typing in one counts the words from the kept content's own, as counting the whole again would.
    @Test
    func typingInAKeptParagraphMeasuresItWhole() async {
        var document = MarkdownParser.parse(SourceBuffer(Self.long + "\n"))
        await document.readAhead(ofLeaf: 0)
        #expect(!document.wantsReadAhead(ofLeaf: 0))
        let replaced = document.replaceText(in: 2..<2, ofLeaf: 0, with: "a b")
        #expect(replaced)
        #expect(document.leaves[0].summary == MarkdownDocument.summary(of: document.content(at: 0)))
    }

    /// The view goes on from its own document after a save, which the session's no longer is: what's read ahead of a key
    /// for one is there for the other, wherever the save moved the paragraph.
    @Test
    func contentReadAheadForTheViewIsThereForTheSession() async {
        var shown = MarkdownParser.parse(SourceBuffer("Before.\n\n" + Self.long + "\n"))
        let replaced = shown.replaceText(in: 0..<0, ofLeaf: 0, with: "Well ")
        #expect(replaced)
        let session = MarkdownSerializer.serialize(shown).document
        #expect(session.wantsReadAhead(ofLeaf: 1))
        await shown.readAhead(ofLeaf: 1)
        #expect(!session.wantsReadAhead(ofLeaf: 1))
        #expect(session.content(at: 1) == Self.withoutKept(session).content(at: 1))
    }

    @Test
    func contentReadBeforeALinkWasDefinedIsntUsedAfter() async {
        var document = MarkdownParser.parse(SourceBuffer("[a] " + Self.long + "\n\nOther\n"))
        await document.readAhead(ofLeaf: 0)
        let replaced = document.replaceText(in: 0..<5, ofLeaf: 1, with: "[a]: /u")
        #expect(replaced)
        document.changeKind(at: 1, to: .raw(.referenceDefinition))
        #expect(document.keptContent(of: document.leaves[0]) == nil)
        #expect(document.content(at: 0).asInline.text.hasPrefix("a word"))
    }

    /// Bytes as long as the kept ones, at their place, in the same containers.
    @Test
    func contentKeptIsntUsedForOtherBytes() async {
        let document = MarkdownParser.parse(SourceBuffer(Self.long + "\n"))
        await document.readAhead(ofLeaf: 0)
        var other = MarkdownParser.parse(SourceBuffer("cord" + Self.long.dropFirst(4) + "\n"))
        other.parsedContent = document.parsedContent
        #expect(other.keptContent(of: other.leaves[0]) == nil)
        #expect(other.content(at: 0).asInline.text.hasPrefix("cord word"))
    }

    @Test
    func aShortParagraphIsntReadAhead() {
        #expect(!MarkdownParser.parse(SourceBuffer("Short.\n")).wantsReadAhead(ofLeaf: 0))
    }

    static let long = Array(repeating: "word", count: MarkdownParser.largeParagraphBytes / 5 + 1).joined(separator: " ")

    /// The leaves whose kept content isn't what parsing them again reads.
    static func staleKeptContent(in document: MarkdownDocument) -> [Int] {
        let reread = withoutKept(document)
        return document.leaves.indices.filter { index in
            guard let kept = document.keptContent(of: document.leaves[index]) else {
                return false
            }
            let content = reread.content(at: index)
            return kept.content != content || kept.summary != MarkdownDocument.summary(of: content)
        }
    }

    private static func withoutKept(_ document: MarkdownDocument) -> MarkdownDocument {
        var document = document
        document.parsedContent = ParsedContentCache()
        return document
    }
}
