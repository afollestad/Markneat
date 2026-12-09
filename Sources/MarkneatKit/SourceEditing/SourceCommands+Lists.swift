import Foundation

/// Bulleted, Numbered, and Task List, line by line: each selected line an item, numbered on from the item before.
extension SourceCommands {
    /// Whether `line`'s innermost item already has `style`.
    static func has(_ style: BlockStyle, _ line: SourceLine) -> Bool {
        guard let marker = line.prefixes.innermost else {
            return false
        }
        switch style {
        case .bulletedList:
            return marker.number == nil && marker.box == nil
        case .numberedList:
            return marker.number != nil && marker.box == nil
        case .taskList:
            return marker.box != nil
        default:
            return false
        }
    }

    static func applyList(
        _ style: BlockStyle, over selection: Range<Int>, in lines: SourceLines, into builder: inout SourceEditBuilder
    ) -> Bool {
        let single = lines.lastLine(of: selection).start == lines.lineStart(at: selection.lowerBound)
        var eligible: [SourceLine] = []
        lines.forEachLine(covering: selection) { line in
            if takesBlockStyle(line), single || !line.isBlank {
                eligible.append(line)
            }
        }
        guard !eligible.isEmpty else {
            return false
        }
        let removing = eligible.allSatisfy { has(style, $0) }
        // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
        if style == .taskList, !removing, eligible.contains(where: { !$0.prefixes.quotes.isEmpty }) {
            return false
        }
        var numbers: [Int: Int] = [:]
        // A new task takes the kind of marker the item before it has, so it goes on that list rather than starting one.
        var taskMarker = "-"
        if style != .bulletedList, let first = eligible.first {
            let column = first.prefixes.innermost?.column ?? first.prefixes.contentStart - first.prefixes.quoteEnd
            let sibling = previousMarker(before: first, column: column, in: lines)
            numbers[column] = sibling?.marker.number.map { $0 + 1 } ?? 1
            if style == .taskList, let sibling {
                let written = sibling.line.text(sibling.marker.range).trimmingCharacters(in: .whitespaces)
                taskMarker = sibling.marker.number == nil ? written : String(written.last ?? ".")
            }
        }
        for line in eligible {
            let prefixes = line.prefixes
            let marker = prefixes.innermost
            if removing, let marker {
                builder.delete((line.start + marker.range.lowerBound)..<(line.start + prefixes.contentStart))
                separate(line, through: textEnd(from: line, in: lines), commandEnd: selection.upperBound, in: lines, into: &builder)
                continue
            }
            let column = marker?.column ?? prefixes.contentStart - prefixes.quoteEnd
            if has(style, line) {
                if let number = marker?.number {
                    numbers[column] = number + 1
                }
                continue
            }
            let written = newMarker(style, replacing: marker, of: line, taskMarker: taskMarker, numbers: &numbers[column, default: 1])
            if let marker {
                builder.replace((line.start + marker.range.lowerBound)..<(line.start + prefixes.contentStart), with: written)
            } else {
                builder.insert(written, at: line.start + prefixes.contentStart)
            }
        }
        return true
    }

    /// The marker `style` writes in place of `marker`: a task keeps the marker's kind, and one without takes
    /// `taskMarker`, a bullet or an ordered list's delimiter.
    private static func newMarker(
        _ style: BlockStyle, replacing marker: SourceLinePrefixes.Marker?, of line: SourceLine, taskMarker: String, numbers: inout Int
    ) -> String {
        switch style {
        case .numberedList:
            defer {
                numbers += 1
            }
            return "\(numbers). "
        case .taskList:
            if let marker {
                return line.text(marker.range).trimmingCharacters(in: .whitespaces) + " [ ] "
            }
            guard taskMarker == "." || taskMarker == ")" else {
                return taskMarker + " [ ] "
            }
            defer {
                numbers += 1
            }
            return "\(numbers)\(taskMarker) [ ] "
        default:
            return "- "
        }
    }

    /// The item before `line` in the list at `column`, going up past blank lines and deeper items' text.
    private static func previousMarker(
        before line: SourceLine, column: Int, in lines: SourceLines
    ) -> (marker: SourceLinePrefixes.Marker, line: SourceLine)? {
        var current = line
        for _ in 0..<listScanLimit {
            guard let previous = lines.previous(before: current), previous.kind == .prose else {
                return nil
            }
            current = previous
            if previous.isBlank {
                continue
            }
            let prefixes = previous.prefixes
            if let marker = prefixes.markers.first(where: { $0.column == column }) {
                return (marker, previous)
            }
            // Text at the list's column, not in an item, has ended it.
            if prefixes.markers.isEmpty, prefixes.contentStart - prefixes.quoteEnd <= column {
                return nil
            }
            // Text less indented has left the list.
            if (prefixes.markers.first?.column ?? prefixes.contentStart - prefixes.quoteEnd) < column {
                return nil
            }
        }
        return nil
    }

    /// The most lines a command reads going up or down a list for an item's siblings.
    static let listScanLimit = 1_000
}
