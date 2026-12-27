import Foundation

/// Insert ▸ Front Matter and Tags: a new line in the front matter to type a field on, made with its fences where there's
/// none, and a tag added through the header's own writer (`FrontMatterFields.applying(_:)`), the caret where its text
/// goes.
extension SourceCommands {
    /// The file's front matter, fences included, with its line endings as `\n` (as `FrontMatterFields` reads them), and its
    /// closing line; nil without one, or one too long for the header to show (`MarkdownDocument.fitsHeader`).
    static func frontMatter(in lines: SourceLines) -> (text: String, closer: SourceLine)? {
        let first = lines.line(startingAt: 0, in: .normal)
        guard first.kind == .frontMatter else {
            return nil
        }
        var current = first
        var breaks = 0
        while let next = lines.next(after: current), next.start < MarkdownDocument.headerLengthLimit, breaks < MarkdownDocument.headerBreakLimit {
            breaks += 1
            if next.kind != .frontMatter {
                return nil
            }
            if case .normal = next.next {
                let text = lines.text.substring(with: NSRange(location: 0, length: next.contentEnd))
                return (text.replacingOccurrences(of: "\r\n", with: "\n"), next)
            }
            current = next
        }
        return nil
    }

    /// The closing one of the fences `insertFrontMatterLine` writes, with only blank lines typed between them yet. The file
    /// reads as two dividers, which match too, so only an insert asks.
    private static func blankFenceCloser(from first: SourceLine, in lines: SourceLines) -> SourceLine? {
        guard first.kind != .frontMatter, first.next == .frontMatterStart else {
            return nil
        }
        var current = first
        for _ in 0..<MarkdownDocument.headerBreakLimit {
            guard let next = lines.next(after: current) else {
                return nil
            }
            if MarkdownLineLexer.isFrontMatterFence(next.units) {
                return next
            }
            guard next.units.allSatisfy(MarkdownLineLexer.isSpace) else {
                return nil
            }
            current = next
        }
        return nil
    }

    static func insertFrontMatterLine(in lines: SourceLines) -> SourceEdit? {
        let first = lines.line(startingAt: 0, in: .normal)
        let ending = lineEnding(near: first, in: lines)
        var builder = SourceEditBuilder()
        if blankFenceCloser(from: first, in: lines) != nil {
            // On the first line: a field after a blank one would leave the `---` a break.
            return SourceEdit(changes: [], selection: first.range.upperBound..<first.range.upperBound)
        }
        if let closer = frontMatter(in: lines)?.closer {
            builder.insert(ending, at: closer.start)
            return builder.edit(in: lines.text, selection: closer.start..<closer.start)
        }
        guard first.kind != .frontMatter else {
            return nil
        }
        // A `---` with a blank line after it reads as a break until a field is typed there.
        builder.insert("---" + ending + ending + "---" + ending + separator(before: first, ending: ending), at: 0)
        let caret = 3 + ending.utf16.count
        return builder.edit(in: lines.text, selection: caret..<caret)
    }

    /// The blank line between new front matter and the text after it, as the rendered view writes it.
    private static func separator(before first: SourceLine, ending: String) -> String {
        first.units.isEmpty ? "" : ending
    }

    static func insertTag(in lines: SourceLines) -> SourceEdit? {
        // A tag no file holds, taken out again once written: where it was is where the caret goes.
        var placeholder = "markneatnewtag"
        let existing = frontMatter(in: lines)?.text
        while existing?.contains(placeholder) == true {
            placeholder += "x"
        }
        let first = lines.line(startingAt: 0, in: .normal)
        let blank = blankFenceCloser(from: first, in: lines).flatMap { closer in
            FrontMatterFields.creating(.addTag(placeholder)).map {
                (replacing: closer.contentEnd, with: $0.replacingOccurrences(of: "\n", with: lineEnding(near: first, in: lines)))
            }
        }
        guard let (replaced, written) = blank ?? frontMatter(.addTag(placeholder), in: lines), let place = written.range(of: placeholder) else {
            return nil
        }
        var builder = SourceEditBuilder()
        builder.replace(0..<replaced, with: written.replacingCharacters(in: place, with: ""))
        let caret = written[..<place.lowerBound].utf16.count
        return builder.edit(in: lines.text, selection: caret..<caret)
    }

    /// The text `edit` makes of the front matter, fences made where there's none, in the file's line endings, and how
    /// many of the text's first units it replaces; nil when it changes nothing, or the front matter is one the header
    /// can't edit.
    static func frontMatter(_ edit: FrontMatterEdit, in lines: SourceLines) -> (replacing: Int, with: String)? {
        let first = lines.line(startingAt: 0, in: .normal)
        let ending = lineEnding(near: first, in: lines)
        let existing = frontMatter(in: lines)
        let written: String?
        if let existing {
            written = FrontMatterFields(reading: existing.text)?.applying(edit)
        } else if first.kind == .frontMatter {
            return nil
        } else {
            written = FrontMatterFields.creating(edit).map { $0 + "\n" + separator(before: first, ending: "\n") }
        }
        return written.map { (existing?.closer.contentEnd ?? 0, $0.replacingOccurrences(of: "\n", with: ending)) }
    }
}
