import Foundation
import Testing

@testable import MarkneatKit

/// Random copies, pastes, and ⌘D duplicates over the corpus, each followed by a save, as autosave makes: a save that
/// reads back as written shows every letter and digit the document did, its lists as the document has them (which
/// list each item is in, and the numbers it shows); one that falls back on reading the file again still wrote them
/// all; and saving again writes the same bytes.
extension DocumentEditFuzzTests {
    @Test(arguments: Fixtures.files)
    func copiesNeverChangeWhatTheDocumentShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed)
        }
    }

    @Test(arguments: specSample)
    func copiesNeverChangeWhatASpecExampleShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed)
        }
    }

    static func fuzzCopies(_ fixture: Fixtures.Document, seed: UInt64) {
        var random = SeededGenerator(seed: seed &* 0x51_7CC1 &+ UInt64(fixture.name.utf8.reduce(0) { $0 &* 31 &+ Int($1) }.magnitude))
        var document = MarkdownParser.parse(fixture.source)
        for step in 0..<20 {
            let before = String(utf8: MarkdownSerializer.serialize(document).bytes)
            guard let edit = randomCopy(of: &document, using: &random) else {
                continue
            }
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            let context: Comment = "\(fixture.name), seed \(seed), step \(step): \(edit) in \(before.prefix(600).debugDescription)"
            #expect(emptiesFollowedInTheirContainers(document).isEmpty, context)
            if saved.isReparsed {
                // Caught, the save still wrote every letter the document showed, however it reads now.
                let written = String(String(utf8: saved.bytes).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
                #expect(letters(written, keep: letters(of: document)), "reparsed: \(context)")
            } else {
                #expect(letters(of: reread) == letters(of: document), context)
                #expect(DocumentEditTests.lists(of: reread) == DocumentEditTests.lists(of: document), context)
            }
            document = saved.document
            #expect(MarkdownSerializer.serialize(document).bytes == saved.bytes, context)
        }
    }

    /// The leaves of empty containers (an empty item, a bare `>`), and paragraphs writing nothing that start their
    /// innermost container, that more of the same container follows: a file has no such block, as the container's first
    /// block is the one after, so the document would show one a reload drops.
    static func emptiesFollowedInTheirContainers(_ document: MarkdownDocument) -> [Int] {
        document.leaves.indices.filter { index in
            let leaf = document.leaves[index]
            let frames = leaf.containers.frames
            guard let innermost = frames.last, index + 1 < document.leaves.count else {
                return false
            }
            let next = document.leaves[index + 1].containers.frames
            let opens = index == 0 || !document.leaves[index - 1].containers.frames.contains { $0.id == innermost.id }
            let showsNothing = leaf.kind == .empty || opens && document.writesBlankLines(leaf)
            return showsNothing && next.count >= frames.count && next[frames.count - 1].id == innermost.id
        }
    }

    /// Duplicates a few blocks, or copies a stretch of the document and pastes it somewhere, and describes it.
    static func randomCopy(of document: inout MarkdownDocument, using random: inout SeededGenerator) -> String? {
        let count = document.leaves.count
        guard count > 0 else {
            return nil
        }
        let first = Int.random(in: 0..<count, using: &random)
        let last = min(count - 1, first + Int.random(in: 0...2, using: &random))
        if Bool.random(using: &random) {
            let copies = document.duplicate(first..<(last + 1))
            return "⌘D on leaves \(first)...\(last) (copies \(copies))"
        }
        let start = DocumentPosition(index: first, offset: Int.random(in: 0...document.content(at: first).length, using: &random))
        let endOffset = Int.random(in: (first == last ? start.offset : 0)...document.content(at: last).length, using: &random)
        let fragment = Bool.random(using: &random)
            ? document.fragment(from: start, to: DocumentPosition(index: last, offset: endOffset))
            : document.fragment(blocks: first..<(last + 1))
        let target = Int.random(in: 0..<count, using: &random)
        // A divider has no text: offset 1 pastes after it.
        let offset = Int.random(in: 0...(document.leaves[target].kind == .thematicBreak ? 1 : document.content(at: target).length), using: &random)
        document.paste(fragment, at: DocumentPosition(index: target, offset: offset))
        return "paste of \(String(utf8: fragment.markdown).prefix(200).debugDescription) at \(target):\(offset)"
    }
}
