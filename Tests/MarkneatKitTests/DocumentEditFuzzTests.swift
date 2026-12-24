import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Random edits of the kinds a person makes (typing Markdown-laden text, Return, Backspace at a block's start, deleting
/// a selection across blocks, block styles, inline formats, list indents, footnotes), each followed by a save, as autosave makes,
/// over the corpus. A save that reads back as written shows every letter the document did (`isLetter`); one that falls
/// back on reading the file again still wrote each block's, in order, among the bytes written for that block, though
/// markup the file now reads differently may hide some; saving again writes the same bytes; and the document as opened,
/// which undo keeps and puts back, still writes its exact bytes after all the edits made to its copies.
///
/// `MARKNEAT_FUZZ_SEEDS` runs that many seeds per document instead of the usual few, for a longer hunt.
struct DocumentEditFuzzTests {
    static let seeds: [UInt64] = (1...UInt64(ProcessInfo.processInfo.environment["MARKNEAT_FUZZ_SEEDS"].flatMap(Int.init) ?? 2)).map { $0 }
    static let editsPerSeed = 40
    /// What typing inserts: words, and the characters Markdown reads as syntax.
    static let typed = [
        "a", "word ", " ", "*", "**", "_", "`", "[", "](u)", "#", "> ", "- ", "1. ", "\\", "<b>", "&amp;", "|", "~~", "é", "中", "😀", "!["
    ]

    /// Every fifth of the GFM spec's examples: small documents of every odd structure Markdown has.
    static let specSample = stride(from: 0, to: Fixtures.specExamples.count, by: 5).map { Fixtures.specExamples[$0] }

    @Test(.serialized, arguments: Fixtures.files)
    func savesNeverLoseWhatTheDocumentShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzz(fixture, seed: seed)
        }
    }

    @Test(.serialized, arguments: specSample)
    func savesNeverLoseWhatASpecExampleShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzz(fixture, seed: seed)
        }
    }

    static func fuzz(_ fixture: Fixtures.Document, seed: UInt64) {
        var random = SeededGenerator(seed: seed &* 0x9E37_79B9 &+ UInt64(fixture.name.utf8.reduce(0) { $0 &* 31 &+ Int($1) }.magnitude))
        // Every paragraph keeps the text its parse read, and the last a save checked its content, which edits and saves must
        // never leave stale.
        var opened = MarkdownParser.parse(
            fixture.source,
            minimumChunkBytes: SafeSplitScanner.defaultMinimumChunkBytes,
            parallelThreshold: SafeSplitScanner.parallelThresholdBytes,
            minimumTextBytes: 0
        )
        opened.parsedContent = ParsedContentCache(minimumBytes: 0)
        var document = opened
        for step in 0..<editsPerSeed {
            let before = String(utf8: MarkdownSerializer.serialize(document).bytes)
            guard let edit = randomEdit(of: &document, using: &random) else {
                continue
            }
            let shown = letters(of: document)
            #expect(ListRunsTests.mismatches(in: document).isEmpty, "list numbers: \(fixture.name), seed \(seed), step \(step): \(edit)")
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            let context: Comment = "\(fixture.name), seed \(seed), step \(step): \(edit) in \(before.prefix(600).debugDescription)"
            #expect(staleParsedTexts(in: document).isEmpty, "edited: \(context)")
            #expect(staleParsedTexts(in: saved.document).isEmpty, "saved: \(context)")
            if saved.isReparsed {
                // The save found the file reads differently than the document said (an edit inside raw HTML or front
                // matter that changed what it is) and took up what it reads: the safety net. What it wrote still holds
                // every letter the document showed, however it reads now.
                #expect(wroteEveryLetter(of: document, in: saved), "reparsed: \(context)")
            } else {
                #expect(letters(of: reread) == shown, context)
            }
            #expect(MarkdownParserTests.staleKeptContent(in: saved.document).isEmpty, "kept: \(context)")
            // A session goes on from what was written.
            document = saved.document
            document.parsedContent = document.parsedContent.minimumBytes == 0 ? document.parsedContent : ParsedContentCache(minimumBytes: 0)
            #expect(MarkdownSerializer.serialize(document).bytes == saved.bytes, context)
        }
        #expect(MarkdownSerializer.serialize(opened).bytes == fixture.source.bytes)
    }

    /// The leaves whose kept text (`MarkdownDocument.parsedText(of:)`) isn't what reading them again shows.
    static func staleParsedTexts(in document: MarkdownDocument) -> [Int] {
        var reread = document
        reread.parsedTexts = [:]
        return document.leaves.indices.filter { index in
            let leaf = document.leaves[index]
            return document.parsedText(of: leaf).map { $0 != LeafContentReader.displayText(of: leaf, in: reread) } ?? false
        }
    }

    /// Every letter the document shows (`isLetter`), in order: the text a save must keep, whatever spacing, escaping, or
    /// structure it writes the text with.
    static func letters(of document: MarkdownDocument) -> String {
        document.leaves.indices.map { letters(ofLeaf: $0, in: document) }.joined()
    }

    /// Whether `saved`, a save of `document` that fell back on reading the file again, wrote every letter each of its
    /// blocks showed, in order, among the bytes written for that block: so no other block's markup (an `&amp;`, a link's
    /// `](u)`) can stand in for a word one of them dropped. Unchecked, the save writes the same bytes, and the document
    /// re-based on them says which bytes each block wrote.
    static func wroteEveryLetter(of document: MarkdownDocument, in saved: SerializedDocument) -> Bool {
        let unchecked = MarkdownSerializer.serialize(document, verifyingContext: false)
        guard unchecked.bytes == saved.bytes else {
            return false
        }
        var written: [BlockID: Range<Int>] = [:]
        for leaf in unchecked.document.leaves.elements(in: unchecked.document.leaves.indices) {
            if case .source(let range) = leaf.body {
                written[leaf.id] = range
            }
        }
        return document.leaves.indices.allSatisfy { index in
            // Blocks that write nothing at the end aren't written (`Writer.unwrittenStart`), and show no letters.
            guard let range = written[document.leaves[index].id] else {
                return letters(ofLeaf: index, in: document).isEmpty
            }
            return letters(writtenLetters(String(utf8: saved.bytes[range])), keep: letters(ofLeaf: index, in: document))
        }
    }

    /// The letters of `markdown` as written, each character reference's followed by the character it stands for
    /// (`&AElig;` as `AEligÆ`): a block shows one or the other, by whether it reads the reference as one.
    static func writtenLetters(_ markdown: String) -> String {
        let read = markdown.replacing(/&#?[A-Za-z0-9]+;/) { match in
            let reference = String(match.output)
            let shows = InlineParser.parse(Array(reference.utf8), references: ReferenceTable()).text
            return shows == reference ? reference : reference + shows
        }
        return String(String.UnicodeScalarView(read.unicodeScalars.filter(isLetter)))
    }

    /// What the fuzz counts as a letter: a letter or digit, or any other character past ASCII but a space or an image's
    /// stand-in (an emoji, `≧`), none of which Markdown reads as markup.
    static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        CharacterSet.alphanumerics.contains(scalar)
            || scalar.value > 0x7F && !CharacterSet.whitespacesAndNewlines.contains(scalar) && scalar != "\u{FFFC}"
    }

    /// Every letter leaf `index` of `document` shows, in order.
    static func letters(ofLeaf index: Int, in document: MarkdownDocument) -> String {
        String(String.UnicodeScalarView(PlainTextProjection.text(of: document.content(at: index)).unicodeScalars.filter(isLetter)))
    }

    /// A block style over a few leaves from `leaf`, if it applies there.
    static func blockStyle(of document: inout MarkdownDocument, at leaf: Int, using random: inout SeededGenerator) -> String? {
        let styles: [BlockStyle] = [.paragraph, .heading(2), .codeBlock, .bulletedList, .numberedList, .taskList, .quote]
        let style = styles.randomElement(using: &random) ?? .paragraph
        let range = leaf..<min(document.leaves.count, leaf + Int.random(in: 1...3, using: &random))
        guard document.canApply(style, to: range), document.apply(style, to: range) != nil else {
            return nil
        }
        return "\(style) on leaves \(range)"
    }

    /// Whether `letters` holds every one of `kept`, in order.
    static func letters(_ letters: String, keep kept: String) -> Bool {
        var remaining = kept.unicodeScalars[...]
        for scalar in letters.unicodeScalars where scalar == remaining.first {
            remaining = remaining.dropFirst()
        }
        return remaining.isEmpty
    }

    /// Makes one random edit, if the one drawn applies, and describes it. Offsets drawn inside a character move to its
    /// edges, as the editor's caret and selections do; later draws take the offsets as drawn, so they stay as they were.
    static func randomEdit(of document: inout MarkdownDocument, using random: inout SeededGenerator) -> String? {
        let count = document.leaves.count
        guard count > 0 else {
            return nil
        }
        let leaf = Int.random(in: 0..<count, using: &random)
        let length = document.content(at: leaf).length
        let drawn = Int.random(in: 0...length, using: &random)
        let offset = characterStart(drawn, inLeaf: leaf, of: document)
        switch Int.random(in: 0..<10, using: &random) {
        case 0...3:
            let drawnEnd = min(length, drawn + (Bool.random(using: &random) ? 0 : Int.random(in: 0...4, using: &random)))
            let end = drawnEnd > drawn ? characterEnd(drawnEnd, inLeaf: leaf, of: document) : offset
            let text = typed.randomElement(using: &random) ?? "a"
            guard document.replaceText(in: offset..<end, ofLeaf: leaf, with: text) else {
                return nil
            }
            return "type \(text.debugDescription) over \(offset)..<\(end) of leaf \(leaf)"
        case 4:
            return document.split(at: DocumentPosition(index: leaf, offset: offset)) != nil ? "Return at \(offset) of leaf \(leaf)" : nil
        case 5:
            guard leaf > 0 else {
                return nil
            }
            return document.mergeWithPrevious(at: leaf) != nil ? "Backspace at the start of leaf \(leaf)" : nil
        case 6:
            let last = min(count - 1, leaf + Int.random(in: 0...2, using: &random))
            let lastLength = document.content(at: last).length
            let drawnEnd = last == leaf ? Int.random(in: drawn...length, using: &random) : Int.random(in: 0...lastLength, using: &random)
            let end = DocumentPosition(index: last, offset: characterEnd(drawnEnd, inLeaf: last, of: document))
            _ = document.delete(from: DocumentPosition(index: leaf, offset: offset), to: end)
            return "delete from \(leaf):\(offset) to \(end.index):\(end.offset)"
        case 7:
            return blockStyle(of: &document, at: leaf, using: &random)
        case 8:
            let format = InlineFormat.allCases.randomElement(using: &random) ?? .bold
            let end = characterEnd(Int.random(in: drawn...length, using: &random), inLeaf: leaf, of: document)
            let start = DocumentPosition(index: leaf, offset: offset)
            guard end > offset, !document.toggle(format, from: start, to: DocumentPosition(index: leaf, offset: end)).isEmpty else {
                return nil
            }
            return "\(format) over \(offset)..<\(end) of leaf \(leaf)"
        default:
            return itemOrFootnoteEdit(of: &document, at: DocumentPosition(index: leaf, offset: offset), using: &random)
        }
    }

    private static func itemOrFootnoteEdit(
        of document: inout MarkdownDocument, at position: DocumentPosition, using random: inout SeededGenerator
    ) -> String? {
        let leaf = position.index
        switch Int.random(in: 0..<3, using: &random) {
        case 0:
            return document.canIndentItem(at: leaf) && document.indentItem(at: leaf) ? "indent leaf \(leaf)" : nil
        case 1:
            return document.outdentItem(at: leaf) ? "outdent leaf \(leaf)" : nil
        default:
            return insertFootnote(in: &document, at: position)
        }
    }

    /// Insert ▸ Footnote at `position`, where the editor offers it: in a paragraph's, heading's or cell's text, or an
    /// empty item or quote. Not while a definition an edit broke holds a `[^` (`[^1]#: `): it shows that text until
    /// it's read again, where the file, the label defined anew, reads a marker.
    private static func insertFootnote(in document: inout MarkdownDocument, at position: DocumentPosition) -> String? {
        let hasText = document.inlineText(at: position.index, covering: position.offset..<position.offset) != nil
        guard hasText || document.leaves[position.index].kind == .empty else {
            return nil
        }
        let holdsBrokenDefinition = document.leaves.indices.contains { index in
            let leaf = document.leaves[index]
            guard leaf.kind == .raw(.footnoteDefinition) || leaf.kind == .raw(.referenceDefinition) else {
                return false
            }
            return document.footnoteLabels(of: leaf).isEmpty && PlainTextProjection.text(of: document.content(at: index)).contains("[^")
        }
        guard !holdsBrokenDefinition else {
            return nil
        }
        let new = document.newFootnote(forMarkerIn: position.index)
        document.insertFootnoteDefinition(labelled: new.label, at: new.index)
        document.insertFootnoteMarker(labelled: new.label, at: position.offset, inLeaf: position.index)
        return "footnote \(new.label) at \(position.offset) of leaf \(position.index), its note at \(new.index)"
    }

    /// `offset` in leaf `leaf`'s text, moved back to the start of the character it falls inside (half a surrogate pair,
    /// a letter and its combining mark), where a caret or a selection's start stops.
    static func characterStart(_ offset: Int, inLeaf leaf: Int, of document: MarkdownDocument) -> Int {
        let text = PlainTextProjection.text(of: document.content(at: leaf)) as NSString
        return offset < text.length ? text.rangeOfComposedCharacterSequence(at: offset).location : offset
    }

    /// `offset` in leaf `leaf`'s text, moved on to the end of the character it falls inside, where a selection's end
    /// stops.
    static func characterEnd(_ offset: Int, inLeaf leaf: Int, of document: MarkdownDocument) -> Int {
        let text = PlainTextProjection.text(of: document.content(at: leaf)) as NSString
        return offset > 0 && offset <= text.length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset - 1)) : offset
    }
}
