import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Random copies, pastes, and ⌘D duplicates over the corpus, each followed by a save, as autosave makes: a save that
/// reads back as written shows every letter the document did (`isLetter`), its lists as the document has them (which
/// list each item is in, and the numbers it shows); one that falls back on reading the file again still wrote them
/// all (`wroteEveryLetter`); and saving again writes the same bytes. Pastes take the copy as it is in memory, and again
/// as the editor's paste reads it from the pasteboard (`throughPasteboard`), apart from the document it came from.
extension DocumentEditFuzzTests {
    @Test(.serialized, arguments: Fixtures.files)
    func copiesNeverChangeWhatTheDocumentShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed)
        }
    }

    @Test(.serialized, arguments: specSample)
    func copiesNeverChangeWhatASpecExampleShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed)
        }
    }

    @Test(.serialized, arguments: Fixtures.files)
    func copiesPastedFromThePasteboardNeverChangeWhatTheDocumentShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed, throughPasteboard: true)
        }
    }

    @Test(.serialized, arguments: specSample)
    func copiesPastedFromThePasteboardNeverChangeWhatASpecExampleShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzzCopies(fixture, seed: seed, throughPasteboard: true)
        }
    }

    static func fuzzCopies(_ fixture: Fixtures.Document, seed: UInt64, throughPasteboard: Bool = false) {
        var random = SeededGenerator(seed: seed &* 0x51_7CC1 &+ UInt64(fixture.name.utf8.reduce(0) { $0 &* 31 &+ Int($1) }.magnitude))
        var document = MarkdownParser.parse(fixture.source)
        for step in 0..<20 {
            let before = String(utf8: MarkdownSerializer.serialize(document).bytes)
            guard let edit = randomCopy(of: &document, throughPasteboard: throughPasteboard, using: &random) else {
                continue
            }
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            let context: Comment = "\(fixture.name), seed \(seed), step \(step): \(edit) in \(before.prefix(600).debugDescription)"
            #expect(emptiesFollowedInTheirContainers(document).isEmpty, context)
            if saved.isReparsed {
                // Caught, the save still wrote every letter the document showed, however it reads now.
                #expect(wroteEveryLetter(of: document, in: saved), "reparsed: \(context)")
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

    /// Duplicates a few blocks, or copies a stretch of the document, checking it would bring the notes it needs
    /// (`missingNotes`), and pastes it somewhere (`throughPasteboard`, as read back from the pasteboard), and describes
    /// it. Half the pastes that land in a table row go into its cell as the editor pastes there; the rest, and every
    /// paste into code, HTML, raw or front matter, go in as Markdown at the place (`paste(_:at:)`), not as the text the
    /// editor types into those blocks.
    static func randomCopy(of document: inout MarkdownDocument, throughPasteboard: Bool = false, using random: inout SeededGenerator) -> String? {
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
        // Offsets inside a character move to its edges, as the editor's selections and caret do (`randomEdit`).
        let drawn = Int.random(in: 0...document.content(at: first).length, using: &random)
        let start = DocumentPosition(index: first, offset: characterStart(drawn, inLeaf: first, of: document))
        let drawnEnd = Int.random(in: (first == last ? drawn : 0)...document.content(at: last).length, using: &random)
        let endOffset = characterEnd(drawnEnd, inLeaf: last, of: document)
        let selected = Bool.random(using: &random)
        let fragment = selected
            ? document.fragment(from: start, to: DocumentPosition(index: last, offset: endOffset))
            : document.fragment(blocks: first..<(last + 1))
        let missing = DocumentEditTests.missingNotes(of: fragment, from: document)
        #expect(missing.isEmpty, "copy of leaves \(first)...\(last) lacks notes \(missing)")
        // Text selected inside one code, HTML, raw or front-matter block, the editor copies as that text alone, and pastes
        // as Markdown (`BlockListEngine.copiedContent()`).
        let kind = document.leaves[first].kind
        let copiedText = selected && first == last && start.offset < endOffset && kind.holdsText && !kind.holdsInlineText
            ? (document.content(at: first).asText as NSString).substring(with: NSRange(start.offset..<endOffset))
            : nil
        let target = Int.random(in: 0..<count, using: &random)
        // A divider has no text: offset 1 pastes after it.
        let targetLength = document.leaves[target].kind == .thematicBreak ? 1 : document.content(at: target).length
        let offset = characterStart(Int.random(in: 0...targetLength, using: &random), inLeaf: target, of: document)
        let pasted = throughPasteboard ? copiedText.map { DocumentFragment(markdown: $0) } ?? Self.throughPasteboard(fragment) : fragment
        let described = String(utf8: pasted.markdown).prefix(200).debugDescription
        // Inside a table row, the editor pastes into the cell the caret or selection starts in, over what's selected of
        // the row (`BlockListEngine.pasteIntoCell`).
        if document.cells(at: target) != nil, Bool.random(using: &random) {
            let other = characterStart(Int.random(in: 0...targetLength, using: &random), inLeaf: target, of: document)
            // Nothing to put in the cell, the editor beeps and changes nothing.
            guard document.cellPaste(pasted, inRowAt: target, from: min(offset, other), to: max(offset, other)).length > 0 else {
                return nil
            }
            document.paste(pasted, inRowAt: target, from: min(offset, other), to: max(offset, other))
            return "paste of \(described) into row \(target) over \(min(offset, other))..<\(max(offset, other))"
        }
        // In a note's source the editor types a paste as text (`BlockListEngine.paste(asPlainText:)`): no blocks land there,
        // where they would part the note into leaves of its kind that define nothing.
        guard document.leaves[target].kind != .raw(.footnoteDefinition) else {
            return nil
        }
        document.paste(pasted, at: DocumentPosition(index: target, offset: offset))
        return "paste of \(described) at \(target):\(offset)"
    }

    /// `fragment` as the editor's paste reads it back from what its copy put on the pasteboard, as
    /// `Sources/MarkneatEditorCore/Clipboard/PasteboardWriter.swift` writes and reads it: the Markdown without its last line
    /// endings, the line break the copy ended right after (as written), its links' definitions, and what else it lost at
    /// its ends (`CopyEdges`, as JSON). (Text copied from inside a code, HTML, raw or front-matter block goes on the
    /// pasteboard as that text: `randomCopy`.)
    static func throughPasteboard(_ fragment: DocumentFragment) -> DocumentFragment {
        var markdown = String(utf8: fragment.markdown)
        while markdown.last?.isNewline == true {
            markdown.removeLast()
        }
        let definitions = fragment.linkDefinitions(in: fragment.markdown)
        let trailingBreak = fragment.trailingBreak.flatMap { HardBreakStyle(written: $0.written) }
        let edges = (try? JSONEncoder().encode(fragment.edges)).flatMap { try? JSONDecoder().decode(CopyEdges.self, from: $0) }
        return DocumentFragment(markdown: markdown, trailingBreak: trailingBreak, definitions: definitions, edges: edges ?? CopyEdges())
    }
}
