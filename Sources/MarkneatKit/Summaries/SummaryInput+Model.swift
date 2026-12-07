import CryptoKit
import Foundation

extension SummaryInput {
    /// The longest line an outline keeps of a heading's first sentence or a paragraph's.
    static let outlineLineLength = 300

    /// A paragraph's or heading's text, as the model reads it.
    private struct Block {
        let text: String
        let isHeading: Bool
        /// `line`'s, counted once: a long note's thousands of blocks are measured more than once.
        let length: Int

        init(text: String, isHeading: Bool) {
            self.text = text
            self.isHeading = isHeading
            length = text.count + (isHeading ? 2 : 0)
        }

        var line: String {
            isHeading ? "# " + text : text
        }
    }

    /// `document`'s text to `end`, whole when it fits in `budget` characters, else an outline of all of it; `nil` when
    /// it's no longer than an excerpt, which then says it all.
    static func modelText(of document: MarkdownDocument, upTo end: Int, budget: Int) -> String? {
        guard budget > excerptLength else {
            return nil
        }
        var blocks: [Block] = []
        var length = 0
        for index in 0..<end {
            let block: Block
            switch document.leaves[index].kind {
            case .paragraph:
                block = Block(text: collapsed(PlainTextProjection.wordText(of: document.content(at: index))), isHeading: false)
            case .heading:
                block = Block(text: collapsed(document.displayText(at: index)), isHeading: true)
            default:
                continue
            }
            if !block.text.isEmpty {
                blocks.append(block)
                length += block.length + 1
            }
        }
        guard length > excerptLength + 1 else {
            return nil
        }
        guard length > budget else {
            return blocks.map(\.line).joined(separator: "\n")
        }
        return outline(of: blocks, budget: budget)
    }

    /// The shortest line an outline is sized for when its paragraphs are longer: blocks are sampled to as many lines as
    /// fit before their sentences are found, which on thousands of paragraphs would take seconds.
    static let shortestOutlineLine = 24

    /// A line of the outline, at `place`: its block's index, then its sentence's within the block.
    private typealias Part = (place: [Int], line: String)

    /// The opening, up to a quarter of `budget`, then the rest's headings and each paragraph's first sentence, each
    /// sampled evenly through the document to fit, headings first, so its end is never what's cut. Room left over,
    /// as a body of a few long paragraphs leaves, takes their later sentences, sampled the same way, the opening's
    /// past where it was cut too.
    private static func outline(of blocks: [Block], budget: Int) -> String {
        var openingCount = 1
        var openingLength = blocks[0].length
        while openingCount < blocks.count, openingLength + blocks[openingCount].length + 1 <= budget / 4 {
            openingLength += blocks[openingCount].length + 1
            openingCount += 1
        }
        let opening = String(blocks.prefix(openingCount).map(\.line).joined(separator: "\n").prefix(budget / 4))
        var room = budget - opening.count
        let rest = blocks.indices.dropFirst(openingCount)
        let headings: [Part] = rest.filter { blocks[$0].isHeading }.map { ([$0], cut(blocks[$0].line)) }
        let paragraphs = rest.filter { !blocks[$0].isHeading }
        // A first sentence is no longer than its paragraph, so short ones, as a checklist's, sample more. Their average
        // goes up to the next multiple of 4, so an edit to an item left out rarely changes the sample, and with it the digest.
        let lengths = paragraphs.reduce(0) { $0 + min(blocks[$1].length, outlineLineLength) + 1 }
        let line = min(shortestOutlineLine, (lengths / max(paragraphs.count, 1) + 4) / 4 * 4)
        let count = min(paragraphs.count, room / line)
        let sentences: [Part] = sampled(paragraphs, count).compactMap { index in
            firstSentence(of: blocks[index].text, name: "").map { ([index, 0], cut($0)) }
        }
        var kept = fitted(headings, room: room / 2)
        kept += fitted(sentences, room: room - length(of: kept))
        room -= length(of: kept)
        if room > budget / 4 {
            // Only the first block is ever cut: any later one that doesn't fit whole is left out of the opening.
            let isCut = blocks[0].length > budget / 4
            let candidates = (isCut && !blocks[0].isHeading ? [0] : []) + paragraphs
            var later: [Part] = []
            for index in sampled(candidates, min(candidates.count, room / shortestOutlineLine)) {
                let text = blocks[index].text
                let sentences = index == 0 ? Self.sentences(of: text, from: budget / 4) : Self.sentences(of: text).dropFirst()
                later += sentences.enumerated().map { ([index, $0.offset + 1], cut($0.element)) }
            }
            kept += fitted(later, room: room)
        }
        return ([opening] + kept.sorted { $0.place.lexicographicallyPrecedes($1.place) }.map(\.line)).joined(separator: "\n")
    }

    private static func length(of parts: [Part]) -> Int {
        parts.reduce(0) { $0 + $1.line.count + 1 }
    }

    /// `text`'s sentences that start at or past its `start`th character, joined where ICU breaks inside a word
    /// (`endsSentence`), as at a URL's `?`.
    private static func sentences(of text: String, from start: Int = 0) -> ArraySlice<String> {
        let startIndex = text.index(text.startIndex, offsetBy: start, limitedBy: text.endIndex) ?? text.endIndex
        var sentences: [String] = []
        var pending = ""
        var pendingStart = text.startIndex
        text.enumerateSubstrings(in: text.startIndex..., options: [.bySentences, .localized]) { substring, range, _, _ in
            if pending.isEmpty {
                pendingStart = range.lowerBound
            }
            pending += substring ?? ""
            let next = range.upperBound == text.endIndex ? nil : text[range.upperBound]
            guard next == nil || endsSentence(pending[...], before: next) else {
                return
            }
            let sentence = pending.trimmingCharacters(in: .whitespaces)
            if pendingStart >= startIndex, !sentence.isEmpty {
                sentences.append(sentence)
            }
            pending = ""
        }
        return sentences[...]
    }

    private static func cut(_ line: String) -> String {
        line.count > outlineLineLength ? String(line.prefix(outlineLineLength - 1)) + "…" : line
    }

    /// As many of `parts` as fit in `room`, evenly spaced and ending with the last.
    private static func fitted(_ parts: [Part], room: Int) -> [Part] {
        var count = parts.count
        while count > 0, length(of: sampled(parts, count)) > room {
            count = min(count - 1, count * 9 / 10)
        }
        return sampled(parts, count)
    }

    private static func sampled<Part>(_ parts: [Part], _ count: Int) -> [Part] {
        guard count > 1 else {
            return count == 1 ? [parts[parts.count - 1]] : []
        }
        return (0..<count).map { parts[$0 * (parts.count - 1) / (count - 1)] }
    }

    static func digest(of text: String) -> String {
        // Not `String(format:)` per byte, which takes 50 times as long as the hash.
        let digits = Array("0123456789abcdef".unicodeScalars)
        var hex = String.UnicodeScalarView()
        for byte in SHA256.hash(data: Data(text.utf8)) {
            hex.append(digits[Int(byte >> 4)])
            hex.append(digits[Int(byte & 0xF)])
        }
        return String(hex)
    }
}
