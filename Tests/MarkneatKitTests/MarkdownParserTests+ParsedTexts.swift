import Foundation
import Testing

@testable import MarkneatKit

/// A large paragraph's or heading's display text, read once by the parse (`MarkdownDocument.parsedText(of:)`), is what
/// reading it again would give.
extension MarkdownParserTests {
    @Test(arguments: Fixtures.all)
    func aParsedTextIsTheDisplayText(_ fixture: Fixtures.Document) {
        let document = MarkdownParser.parse(
            fixture.source,
            minimumChunkBytes: 4_096,
            parallelThreshold: 0,
            minimumTextBytes: 0
        )
        var reread = document
        reread.parsedTexts = [:]
        for (index, leaf) in document.leaves.enumerated() {
            guard let parsed = document.parsedText(of: leaf) else {
                continue
            }
            #expect(parsed == LeafContentReader.displayText(of: leaf, in: reread), "\(fixture.name) leaf \(index)")
            #expect(leaf.summary == LeafContentReader.summary(of: leaf, in: reread), "\(fixture.name) leaf \(index)")
        }
        if document.references.isEmpty {
            let leaves = Array(document.leaves)
            let readable = leaves.indices.filter { index in
                switch leaves[index].kind {
                case .paragraph, .heading:
                    break
                default:
                    return false
                }
                // One a table splits off is read anew, as is a node shown as its source (`[](url)`), unlike inline HTML.
                if index + 1 < leaves.count, case .tableRow = leaves[index + 1].kind {
                    return false
                }
                let content = LeafContentReader.content(of: leaves[index], in: document).asInline
                return !content.spans.contains { span in
                    guard case .raw = span.style else {
                        return false
                    }
                    return !(content.text as NSString).substring(with: NSRange(span.range)).hasPrefix("<")
                }
            }.map { leaves[$0] }
            #expect(readable.allSatisfy { document.parsedText(of: $0) != nil }, "\(fixture.name)")
        }
    }

    @Test
    func aLargeParagraphKeepsItsText() {
        let paragraph = String(repeating: "word *em* ", count: 40)
        let document = parsed("# Title\n\n" + paragraph + "\n\nShort.\n", minimumTextBytes: 300)
        #expect(document.parsedTexts.count == 1)
        #expect(document.parsedText(of: document.leaves[1]) == Array(repeating: "word em", count: 40).joined(separator: " "))
        #expect(document.parsedText(of: document.leaves[2]) == nil)
    }

    /// The parse reads a chunk's texts against that chunk's definitions alone, even one the document's table skips (a
    /// `^` label in a task box, which defines no footnote there).
    @Test(arguments: [
        "[a]: /u\n\nSee [a].\n",
        "See [a].\n\n[a]: /u\n",
        "See [a][^1].\n\n[^1]: A note.\n",
        "- [ ] [^x]: https://u\n\nSee [^x] and [t][^x].\n"
    ])
    func aDocumentWithDefinitionsReadsItsTextsAgain(_ source: String) {
        let document = parsed(source)
        var reread = document
        reread.parsedTexts = [:]
        for leaf in document.leaves {
            #expect(LeafContentReader.displayText(of: leaf, in: document) == LeafContentReader.displayText(of: leaf, in: reread))
        }
    }

    @Test
    func aParagraphATableSplitsOffKeepsNoText() {
        let document = parsed("Run `a\\|b` now\n| x | y |\n| - | - |\n")
        #expect(document.parsedText(of: document.leaves[0]) == nil)
        #expect(LeafContentReader.displayText(of: document.leaves[0], in: document) == "Run a\\|b now")
    }

    @Test
    func aDefinitionAddedLaterReadsTheTextAgain() {
        var document = parsed("See [a].\n\nOther\n")
        #expect(LeafContentReader.displayText(of: document.leaves[0], in: document) == "See [a].")
        let replaced = document.replaceText(in: 0..<5, ofLeaf: 1, with: "[a]: /u")
        #expect(replaced)
        document.changeKind(at: 1, to: .raw(.referenceDefinition))
        #expect(document.references.definition(for: "a") != nil)
        #expect(LeafContentReader.displayText(of: document.leaves[0], in: document) == "See a.")
    }

    /// Deleting the heading before it reprefixes it (`.moved`), under the same containers.
    @Test
    func aParagraphAfterAnEditKeepsItsText() {
        var document = parsed("# Title\n\nSome *long* paragraph.\n")
        document.delete(0..<1)
        #expect(document.parsedText(of: document.leaves[0]) == "Some long paragraph.")
    }

    /// An item made a paragraph is written under other prefixes, and reads anew.
    @Test
    func aSaveKeepsTheTextsOfWhatItCopies() {
        let long = Array(repeating: "word", count: MarkdownParser.largeParagraphBytes / 5 + 1).joined(separator: " ")
        var document = MarkdownParser.parse(SourceBuffer("# Title\n\n" + long + "\n\n- " + long + "\n"))
        let unwrapped = document.unwrapStart(at: 2)
        #expect(unwrapped)
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.map { saved.document.parsedText(of: $0) } == [nil, long, nil])
    }

    /// Return at the heading's end reprefixes the paragraph after it (`.moved`), which the save then writes again.
    @Test
    func aSaveKeepsTheTextOfAParagraphWrittenAgainAsItWas() {
        let long = Array(repeating: "word", count: MarkdownParser.largeParagraphBytes / 5 + 1).joined(separator: " ")
        var document = MarkdownParser.parse(SourceBuffer("# Title\n\n" + long + "\n"))
        _ = document.split(at: DocumentPosition(index: 0, offset: 5))
        let saved = MarkdownSerializer.serialize(document)
        #expect(!saved.isReparsed)
        #expect(saved.document.leaves.map { saved.document.parsedText(of: $0) } == [nil, nil, long])
    }

    @Test
    func aReloadKeepsTheTexts() {
        let previous = parsed("One.\n\nTwo.\n", minimumTextBytes: .max)
        let reloaded = parsed("Zero.\n\nOne.\n\nTwo.\n").adoptingIdentities(from: previous)
        #expect(reloaded.leaves.map { reloaded.parsedText(of: $0) } == ["Zero.", "One.", "Two."])
        #expect(reloaded.leaves[1].id == previous.leaves[0].id)
    }

    @Test
    func aReparsedSaveKeepsTheTexts() {
        let long = Array(repeating: "word", count: MarkdownParser.largeParagraphBytes / 5 + 1).joined(separator: " ")
        let document = parsed("One.\n\n" + long + "\n")
        let reparsed = document.reparsedKeepingIdentities(writtenLeaves: Array(document.leaves))
        #expect(reparsed.leaves.map { reparsed.parsedText(of: $0) } == [nil, long])
    }

    private func parsed(_ markdown: String, minimumTextBytes: Int = 0) -> MarkdownDocument {
        MarkdownParser.parse(SourceBuffer(markdown), minimumChunkBytes: .max, parallelThreshold: .max, minimumTextBytes: minimumTextBytes)
    }
}
