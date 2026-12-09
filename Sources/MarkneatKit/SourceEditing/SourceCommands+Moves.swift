import Foundation

/// Format ▸ Move Block Up and Down: the selected lines, whole, past the line above or below, the selection going with
/// them. Front matter stays first.
extension SourceCommands {
    public static func moveLines(down: Bool, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> SourceEdit? {
        let lines = SourceLines(text: text, states: states)
        let selection = selection.location..<NSMaxRange(selection)
        let first = lines.line(at: selection.lowerBound)
        let last = lines.lastLine(of: selection)
        guard first.kind != .frontMatter, let neighbor = down ? lines.next(after: last) : lines.previous(before: first),
              neighbor.kind != .frontMatter, !neighbor.range.isEmpty else {
            return nil
        }
        let block = text.substring(with: NSRange(location: first.start, length: last.contentEnd - first.start))
        let neighborText = neighbor.text(0..<neighbor.units.count)
        var builder = SourceEditBuilder()
        let shift: Int
        if down {
            // The last line keeps having no ending.
            let between = neighbor.ending.isEmpty ? last.ending : neighbor.ending
            let after = neighbor.ending.isEmpty ? "" : last.ending
            builder.replace(first.start..<neighbor.range.upperBound, with: neighborText + between + block + after)
            shift = neighborText.utf16.count + between.utf16.count
        } else {
            let between = last.ending.isEmpty ? neighbor.ending : last.ending
            let after = last.ending.isEmpty ? "" : neighbor.ending
            builder.replace(neighbor.start..<last.range.upperBound, with: block + between + neighborText + after)
            shift = -(first.start - neighbor.start)
        }
        // The text keeps its length; a selection taking in a last line's ending it no longer has stops at the end.
        let moved = min(selection.lowerBound + shift, text.length)..<min(selection.upperBound + shift, text.length)
        return builder.edit(in: text, selection: moved)
    }

    /// Whether there's a line to move past, and front matter is in neither.
    public static func canMoveLines(down: Bool, in text: NSString, selection: NSRange, states: @escaping SourceLineStates) -> Bool {
        let lines = SourceLines(text: text, states: states)
        let first = lines.line(at: selection.location)
        guard first.kind != .frontMatter else {
            return false
        }
        if down {
            let last = lines.lastLine(of: selection.location..<NSMaxRange(selection))
            return last.range.upperBound < text.length
        }
        return first.start > 0 && lines.previous(before: first)?.kind != .frontMatter
    }
}
