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

    static func insertFrontMatterLine(in lines: SourceLines) -> SourceEdit? {
        let first = lines.line(startingAt: 0, in: .normal)
        let ending = lineEnding(near: first, in: lines)
        var builder = SourceEditBuilder()
        if first.kind == .frontMatter {
            guard let closer = frontMatter(in: lines)?.closer else {
                return nil
            }
            builder.insert(ending, at: closer.start)
            return builder.edit(in: lines.text, selection: closer.start..<closer.start)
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
        let first = lines.line(startingAt: 0, in: .normal)
        let ending = lineEnding(near: first, in: lines)
        let existing = frontMatter(in: lines)
        if existing == nil, first.kind == .frontMatter {
            return nil
        }
        // A tag no file holds, taken out again once written: where it was is where the caret goes.
        var placeholder = "markneatnewtag"
        while existing?.text.contains(placeholder) == true {
            placeholder += "x"
        }
        let written: String?
        if let existing {
            written = FrontMatterFields(reading: existing.text)?.applying(.addTag(placeholder))
        } else {
            written = FrontMatterFields.creating(.addTag(placeholder)).map { $0 + "\n" + separator(before: first, ending: "\n") }
        }
        guard let written, let place = written.range(of: placeholder) else {
            return nil
        }
        let caretText = String(written[..<place.lowerBound]).replacingOccurrences(of: "\n", with: ending)
        let result = written.replacingCharacters(in: place, with: "").replacingOccurrences(of: "\n", with: ending)
        var builder = SourceEditBuilder()
        builder.replace(0..<(existing?.closer.contentEnd ?? 0), with: result)
        let caret = caretText.utf16.count
        return builder.edit(in: lines.text, selection: caret..<caret)
    }
}
