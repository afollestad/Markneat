import Foundation

/// Insert ▸ Footnote: a marker at the end of the selection and its note at the end of the file, numbered after the notes
/// the file defines as the rendered view numbers them (`MarkdownDocument.footnoteLabel(after:)`), the caret going into
/// the note.
extension SourceCommands {
    /// The label a new note gets: after the highest number a note in `text` is labelled with. Reads the whole text, for
    /// a command to run, never a menu to ask.
    public static func footnoteLabel(in text: NSString, states: @escaping SourceLineStates) -> String {
        let lines = SourceLines(text: text, states: states)
        var keys: [String] = []
        var searched = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: "[^", options: .literal, range: searched)
            guard found.location != NSNotFound else {
                break
            }
            let line = lines.line(at: found.location)
            // A note's opening starts its line, past its containers' markers; outside any, four spaces make it code.
            let prefixes = line.prefixes
            let offset = found.location - line.start
            if line.kind == .prose, prefixes.contentStart == offset, !prefixes.markers.isEmpty || !prefixes.quotes.isEmpty || offset <= 3 {
                let opening = Array(line.text(offset..<line.units.count).utf8)[...]
                if FootnoteReader.opensDefinition(opening) {
                    keys += FootnoteReader.labels(in: opening).map { ReferenceTable.footnoteKey(for: String(utf8: $0)) }
                }
            }
            // Only a line's first `[^` can open a note.
            let next = line.range.upperBound
            searched = NSRange(location: next, length: text.length - next)
        }
        return MarkdownDocument.footnoteLabel(after: keys)
    }

    public static func footnote(label: String, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        // A selection reaching the start of a line (a triple-click's) ends on the line before.
        let line = lines.lastLine(of: selection.location..<NSMaxRange(selection))
        guard let place = footnotePlace(on: line, after: NSMaxRange(selection)) else {
            return nil
        }
        let marker = "[^\(label)]"
        let end = text.length
        let last = lines.line(at: end)
        let ending = lineEnding(near: last, in: lines)
        // The marker fills the line it goes on, which may be blank until it does.
        let markerLine = lines.lineStart(at: place)
        let separator: String
        if !last.units.isEmpty || markerLine == last.start {
            separator = ending + ending
        } else if let previous = lines.previous(before: last), !previous.isBlank || markerLine == previous.start {
            separator = last.start == end && end > 0 ? ending : ""
        } else {
            separator = ""
        }
        let note = separator + "[^\(label)]: "
        var builder = SourceEditBuilder()
        if place == end {
            builder.insert(marker + note, at: place)
        } else {
            builder.insert(marker, at: place)
            builder.insert(note, at: end)
        }
        let caret = end + marker.utf16.count + note.utf16.count
        return builder.edit(in: text, selection: caret..<caret)
    }

    /// Where a note's marker goes for a selection ending at `end` on `line`: there, kept to the line's text. Nil on a line
    /// that takes no inlines, or in code, which can hold no marker.
    static func footnotePlace(on line: SourceLine, after end: Int) -> Int? {
        guard line.takesInlines else {
            return nil
        }
        let inline = line.prefixes.inlineRange(in: line.units)
        let offset = min(max(end - line.start, inline.lowerBound), inline.upperBound)
        return LineInlines(line.units, in: inline).codeSpan(containing: offset) == nil ? line.start + offset : nil
    }
}
