import Foundation
import Testing

@testable import MarkneatKit

/// Random edits of the kinds a person makes (typing Markdown-laden text, Return, Backspace at a block's start, deleting
/// a selection across blocks, block styles, inline formats, list indents), each followed by a save, as autosave makes,
/// over the corpus. A save that reads back as written shows every letter and digit the document did; one that falls back
/// on reading the file again still wrote them all, in order, though markup the file now reads differently may hide
/// some; saving again writes the same bytes; and the document as opened, which undo keeps and puts back, still writes
/// its exact bytes after all the edits made to its copies.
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

    @Test(arguments: Fixtures.files)
    func savesNeverLoseWhatTheDocumentShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzz(fixture, seed: seed)
        }
    }

    @Test(arguments: specSample)
    func savesNeverLoseWhatASpecExampleShows(_ fixture: Fixtures.Document) {
        for seed in Self.seeds {
            Self.fuzz(fixture, seed: seed)
        }
    }

    static func fuzz(_ fixture: Fixtures.Document, seed: UInt64) {
        var random = SeededGenerator(seed: seed &* 0x9E37_79B9 &+ UInt64(fixture.name.utf8.reduce(0) { $0 &* 31 &+ Int($1) }.magnitude))
        let opened = MarkdownParser.parse(fixture.source)
        var document = opened
        for step in 0..<editsPerSeed {
            let before = String(utf8: MarkdownSerializer.serialize(document).bytes)
            guard let edit = randomEdit(of: &document, using: &random) else {
                continue
            }
            let shown = letters(of: document)
            let saved = MarkdownSerializer.serialize(document)
            let reread = MarkdownParser.parse(SourceBuffer(bytes: saved.bytes))
            let context: Comment = "\(fixture.name), seed \(seed), step \(step): \(edit) in \(before.prefix(600).debugDescription)"
            if saved.isReparsed {
                // The save found the file reads differently than the document said (an edit inside raw HTML or front
                // matter that changed what it is) and took up what it reads: the safety net. What it wrote still holds
                // every letter the document showed, however it reads now.
                let written = String(String(utf8: saved.bytes).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
                #expect(letters(written, keep: shown), "reparsed: \(context)")
            } else {
                #expect(letters(of: reread) == shown, context)
            }
            // A session goes on from what was written.
            document = saved.document
            #expect(MarkdownSerializer.serialize(document).bytes == saved.bytes, context)
        }
        #expect(MarkdownSerializer.serialize(opened).bytes == fixture.source.bytes)
    }

    /// Every letter and digit the document shows, in order: the text a save must keep, whatever spacing, escaping, or
    /// structure it writes the text with.
    static func letters(of document: MarkdownDocument) -> String {
        var letters = ""
        for index in document.leaves.indices {
            letters.unicodeScalars.append(contentsOf: PlainTextProjection.text(of: document.content(at: index)).unicodeScalars.filter {
                CharacterSet.alphanumerics.contains($0)
            })
        }
        return letters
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

    /// Makes one random edit, if the one drawn applies, and describes it.
    static func randomEdit(of document: inout MarkdownDocument, using random: inout SeededGenerator) -> String? {
        let count = document.leaves.count
        guard count > 0 else {
            return nil
        }
        let leaf = Int.random(in: 0..<count, using: &random)
        let length = document.content(at: leaf).length
        let offset = Int.random(in: 0...length, using: &random)
        switch Int.random(in: 0..<10, using: &random) {
        case 0...3:
            let end = min(length, offset + (Bool.random(using: &random) ? 0 : Int.random(in: 0...4, using: &random)))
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
            let endOffset = last == leaf ? Int.random(in: offset...length, using: &random) : Int.random(in: 0...lastLength, using: &random)
            let end = DocumentPosition(index: last, offset: endOffset)
            _ = document.delete(from: DocumentPosition(index: leaf, offset: offset), to: end)
            return "delete from \(leaf):\(offset) to \(end.index):\(end.offset)"
        case 7:
            return blockStyle(of: &document, at: leaf, using: &random)
        case 8:
            let format = InlineFormat.allCases.randomElement(using: &random) ?? .bold
            let end = Int.random(in: offset...length, using: &random)
            let start = DocumentPosition(index: leaf, offset: offset)
            guard end > offset, !document.toggle(format, from: start, to: DocumentPosition(index: leaf, offset: end)).isEmpty else {
                return nil
            }
            return "\(format) over \(offset)..<\(end) of leaf \(leaf)"
        default:
            if Bool.random(using: &random) {
                return document.canIndentItem(at: leaf) && document.indentItem(at: leaf) ? "indent leaf \(leaf)" : nil
            }
            return document.outdentItem(at: leaf) ? "outdent leaf \(leaf)" : nil
        }
    }
}
