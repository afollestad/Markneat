import Foundation

/// A paragraph's text as Code Block shows it, and a code block's as Paragraph reads it back: Markdown, a line per line
/// break, so the style comes off as it went on.
extension LeafContent {
    /// The content as Code Block shows a paragraph: each line's Markdown, a line of plain text written as it reads
    /// unless Markdown would read it otherwise (`*a*` written escaped), so Paragraph reads each line back as it was
    /// (`InlineContent(markdownLines:references:)`); `references` resolve the reference links Markdown would read.
    func codeText(references: ReferenceTable) -> String {
        guard case .inline(let inline) = self else {
            return asText
        }
        let units = Array(inline.text.utf16)
        var lines: [Range<Int>] = []
        var start = 0
        for span in inline.spans where span.style.isBreak && span.range.lowerBound >= start {
            lines.append(start..<span.range.lowerBound)
            start = span.range.upperBound
        }
        lines.append(start..<units.count)
        // The lines a style reaches, which are written as Markdown; the rest are plain text, taken as they are where they
        // read as themselves, so a long plain paragraph isn't copied whole (`slice`) for each of its lines.
        var styled = [Bool](repeating: false, count: lines.count)
        for span in inline.spans where !span.style.isBreak {
            var line = Self.firstLine(in: lines, endingAtOrAfter: span.range.lowerBound)
            while line < lines.count, lines[line].lowerBound <= span.range.upperBound {
                styled[line] = true
                line += 1
            }
        }
        return lines.indices.map { index in
            if !styled[index] {
                // Written afresh, plain text would be escaped where it needn't be (`2 \* 3`).
                let text = String(decoding: units[lines[index]], as: UTF16.self)
                let read = InlineParser.parse(Array(text.utf8), references: references)
                if read.text == text, read.spans.isEmpty {
                    return text
                }
            }
            // With its origins, which keep the source it was read from (`\*` where it was written so), and as a save writes
            // it: plainly where that reads back, else in the safe form, as for text typed since the last save, which has no
            // origins (`[docs]` where `docs` is defined, which a link would take).
            let line = inline.slice(lines[index])
            return line.paragraphMarkdown(safe: false, references: references)
                ?? line.paragraphMarkdown(safe: true, references: references)
                ?? InlineSerializer(content: line, context: .paragraph, safe: true).markdown()
        }.joined(separator: "\n")
    }

    /// The first of `lines` (in order) that ends at or after `offset`.
    private static func firstLine(in lines: [Range<Int>], endingAtOrAfter offset: Int) -> Int {
        var low = 0
        var high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].upperBound < offset {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low
    }
}

extension InlineContent {
    /// `text`, a code block's lines, as a paragraph's hard-broken lines, each line's Markdown read as cmark-gfm reads a
    /// paragraph's (`references` resolving its reference links). Lines are read apart, as `LeafContent.codeText` writes
    /// them (`paragraphLine`). Source written as it is pairs across lines once the paragraph is read whole (`<em>` …
    /// `</em>`, a backtick a kept origin writes), which lines read apart don't show: where two lines hold such source,
    /// the paragraph is read again whole, and those lines go as text unless it reads back.
    init(markdownLines text: String, references: ReferenceTable) {
        let lines = text.components(separatedBy: "\n")
        let read = lines.indices.map { Self.paragraphLine(lines[$0], references: references, continuing: $0 > 0) }
        let asWritten = read.indices.filter { !read[$0].origins.isEmpty || read[$0].spans.contains { $0.style == .raw } }
        let content = Self.joiningLines(read)
        guard asWritten.count > 1, content.paragraphMarkdown(safe: false, references: references) == nil else {
            self = content
            return
        }
        var plain = read
        for index in asWritten {
            plain[index] = InlineContent(text: lines[index])
        }
        self = Self.joiningLines(plain)
    }

    /// `lines` one after another, a hard break between each two.
    private static func joiningLines(_ lines: [InlineContent]) -> InlineContent {
        var display = ""
        var spans: [InlineSpan] = []
        var origins: [InlineOrigin] = []
        var length = 0
        func shifted(_ range: Range<Int>) -> Range<Int> {
            (range.lowerBound + length)..<(range.upperBound + length)
        }
        for (number, line) in lines.enumerated() {
            if number > 0 {
                display += "\u{2028}"
                spans.append(InlineSpan(length..<(length + 1), .hardBreak(.backslash)))
                length += 1
            }
            display += line.text
            spans += line.spans.map { InlineSpan(shifted($0.range), $0.style) }
            origins += line.origins.map { InlineOrigin(displayRange: shifted($0.displayRange), source: $0.source) }
            length += line.text.utf16.count
        }
        return InlineContent(text: display, spans: spans, origins: origins)
    }

    /// A code line read as a paragraph's line, as a save will write it: without its origins, as code made a paragraph
    /// always was (`init(plain:)`), since an origin per line would make each save of a long paragraph take the square of
    /// its lines. A styled line, or one holding HTML (`<div>` starting it reads as a block of its own), goes so only
    /// where it reads back so; else with its origins, which keep the line's bytes (a space the serializer would move out
    /// of `<u>`); else as text. A plain line the serializer escapes as it needs (`[^1\]: note`). A line after the first
    /// (`continuing`) is checked as one: a tag alone on it (`<img src="logo.png" width="200">`) reads as the paragraph's
    /// inline HTML there, though alone it would start an HTML block.
    private static func paragraphLine(_ line: String, references: ReferenceTable, continuing: Bool) -> InlineContent {
        let read = InlineParser.parse(Array(line.utf8), references: references)
        var fresh = read
        fresh.origins = []
        guard !read.spans.isEmpty || line.utf8.contains(UInt8(ascii: "<")) else {
            return fresh
        }
        return [fresh, read].first { $0.paragraphMarkdown(safe: false, references: references, continuing: continuing) != nil }
            ?? InlineContent(text: line)
    }
}

private extension InlineContent {
    /// This content's Markdown as a paragraph's, written plainly or in the serializer's `safe` form, when it reads back
    /// as this content (`references` resolving its reference links): as a paragraph's first line, or, `continuing`, as
    /// a line after a hard break, where a code block's lines go as a paragraph's (`joiningLines`).
    func paragraphMarkdown(safe: Bool, references: ReferenceTable, continuing: Bool = false) -> String? {
        let written = InlineSerializer(content: self, context: .paragraph, safe: safe).markdown()
        guard continuing else {
            return ReparseVerifier.readsBack([written], as: .paragraph, content: .inline(self), references: references) ? written : nil
        }
        let lead = InlineContent(text: "x")
        let joined = InlineContent.joiningLines([lead, self])
        return ReparseVerifier.readsBack(["x\\", written], as: .paragraph, content: .inline(joined), references: references) ? written : nil
    }
}
