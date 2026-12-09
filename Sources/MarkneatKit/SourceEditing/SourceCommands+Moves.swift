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
        let region: Range<Int>
        let moved: String
        let shift: Int
        let neighborStart: Int
        if down {
            // The last line keeps having no ending.
            let between = neighbor.ending.isEmpty ? last.ending : neighbor.ending
            let after = neighbor.ending.isEmpty ? "" : last.ending
            region = first.start..<neighbor.range.upperBound
            moved = neighborText + between + block + after
            shift = neighborText.utf16.count + between.utf16.count
            neighborStart = first.start
        } else {
            let between = last.ending.isEmpty ? neighbor.ending : last.ending
            let after = last.ending.isEmpty ? "" : neighbor.ending
            region = neighbor.start..<last.range.upperBound
            moved = block + between + neighborText + after
            shift = -(first.start - neighbor.start)
            neighborStart = neighbor.start + block.utf16.count + between.utf16.count
        }
        // Positions from here on are in the text after the move, which keeps its length.
        let numbers = numberChanges(past: neighbor, block: (first, last), down: down, in: lines) { line in
            line.start == neighbor.start ? neighborStart : line.start + (region.contains(line.start) ? shift : 0)
        }
        let result = NSMutableString(string: moved)
        var builder = SourceEditBuilder()
        for change in numbers.reversed() {
            guard change.range.lowerBound < region.upperBound else {
                // The item that was after the selection, which the move doesn't take in.
                builder.replace(change.range, with: change.text)
                continue
            }
            let range = NSRange(location: change.range.lowerBound - region.lowerBound, length: change.range.count)
            result.replaceCharacters(in: range, with: change.text)
        }
        // A selection taking in a last line's ending it no longer has stops at the end.
        let start = SourceEditBuilder.map(min(selection.lowerBound + shift, text.length), through: numbers, forward: true)
        let end = SourceEditBuilder.map(min(selection.upperBound + shift, text.length), through: numbers, forward: false)
        builder.replace(region, with: result as String)
        return builder.edit(in: text, selection: start..<max(start, end))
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

    /// The numbers a move changes, so no numbered sublist starts past 1: it couldn't interrupt its parent's text. `start`
    /// gives where a line starts after the move.
    private static func numberChanges(
        past neighbor: SourceLine,
        block: (first: SourceLine, last: SourceLine),
        down: Bool,
        in lines: SourceLines,
        start: (SourceLine) -> Int
    ) -> [SourceEdit.Change] {
        var renumbered = renumbering(past: neighbor, block: block, down: down, in: lines)
        if renumbered.isEmpty,
           let item = restarted(past: neighbor, block: block, down: down, in: lines)
            ?? captured(past: neighbor, block: block, down: down, in: lines) {
            renumbered = [(item, 1)]
        }
        return renumbered.map { line, number in
            let marker = line.prefixes.markers[0].range
            let digits = start(line) + marker.lowerBound
            let count = line.text(marker).prefix { $0.isASCII && $0.isNumber }.utf16.count
            return SourceEdit.Change(range: digits..<(digits + count), text: String(number))
        }
    }

    /// The numbered items in the selected `block` that trade places with a numbered `neighbor`, each with the number its
    /// new place takes; nothing when the block runs past their list. In order after the move.
    private static func renumbering(
        past neighbor: SourceLine,
        block: (first: SourceLine, last: SourceLine),
        down: Bool,
        in lines: SourceLines
    ) -> [(line: SourceLine, number: Int)] {
        guard neighbor.kind == .prose, let key = neighbor.prefixes.markers.first, let number = key.number else {
            return []
        }
        let delimiter = markerText(key, of: neighbor).last
        func sibling(_ line: SourceLine) -> Int? {
            guard line.kind == .prose, let marker = line.prefixes.markers.first, marker.column == key.column,
                  marker.quoteDepth == key.quoteDepth, markerText(marker, of: line).last == delimiter else {
                return nil
            }
            return marker.number
        }
        // Nearest the neighbor first.
        var items: [(line: SourceLine, number: Int)] = []
        var holdsMore = false
        var line = down ? block.last : block.first
        let end = down ? block.first : block.last
        for _ in 0..<listScanLimit {
            if let number = sibling(line) {
                items.append((line, number))
            } else if !line.isBlank {
                holdsMore = true
                guard line.prefixes.quotes.count >= key.quoteDepth || line.kind == .code,
                      indentation(of: line, quoteDepth: key.quoteDepth) > key.column else {
                    return []
                }
            }
            guard line.start != end.start else {
                break
            }
            guard let next = down ? lines.previous(before: line) : lines.next(after: line) else {
                return []
            }
            line = next
        }
        guard !items.isEmpty, line.start == end.start else {
            return []
        }
        let places = down ? [(neighbor, number)] + items.reversed() : items + [(neighbor, number)]
        let numbers = down ? items.reversed().map(\.number) + [number] : [number] + items.map(\.number)
        // A wider number would leave the lines under its item short of its text, out of it.
        if holdsMore, zip(places, numbers).contains(where: { place, number in
            place.line.start != neighbor.start && String(number).count > String(place.number).count
        }) {
            return []
        }
        return zip(places, numbers).compactMap { place, number in place.number == number ? nil : (place.line, number) }
    }

    /// The numbered item a move puts first under a shallower item (`- b`), or leaves first there, to start at 1.
    private static func restarted(
        past neighbor: SourceLine,
        block: (first: SourceLine, last: SourceLine),
        down: Bool,
        in lines: SourceLines
    ) -> SourceLine? {
        guard neighbor.kind == .prose, block.first.kind == .prose, let parent = neighbor.prefixes.markers.first,
              let moved = block.first.prefixes.markers.first, moved.number != nil, moved.quoteDepth == parent.quoteDepth,
              moved.column > parent.column else {
            return nil
        }
        let first = down ? block.first : nextMarked(after: block.last, under: moved, in: lines)
        guard let item = first, item.kind == .prose, let marker = item.prefixes.markers.first, let number = marker.number, number != 1,
              marker.column == moved.column, marker.quoteDepth == moved.quoteDepth,
              markerText(marker, of: item).last == markerText(moved, of: block.first).last else {
            return nil
        }
        return item
    }

    /// The numbered item a move puts first under the selection's shallower item: a deeper `neighbor` it goes up past, or
    /// the one after a `neighbor` it goes down past. To start at 1.
    private static func captured(
        past neighbor: SourceLine,
        block: (first: SourceLine, last: SourceLine),
        down: Bool,
        in lines: SourceLines
    ) -> SourceLine? {
        guard neighbor.kind == .prose, block.first.kind == .prose, let key = neighbor.prefixes.markers.first, key.number != nil,
              let moved = block.first.prefixes.markers.first, moved.quoteDepth == key.quoteDepth, moved.column < key.column else {
            return nil
        }
        // The neighbor isn't the first child of the block's nearest item at or left of its column when it joins that
        // item's list or sits short of its text.
        var line = block.last
        for _ in 0..<listScanLimit {
            if line.kind == .prose, let marker = line.prefixes.markers.first, marker.quoteDepth == key.quoteDepth,
               marker.column <= key.column {
                guard marker.column < key.column, marker.contentColumn <= key.column else {
                    return nil
                }
                break
            }
            guard line.start != block.first.start, let previous = lines.previous(before: line) else {
                break
            }
            line = previous
        }
        let first = down ? nextMarked(after: neighbor, under: key, in: lines) : neighbor
        guard let item = first, item.kind == .prose, let marker = item.prefixes.markers.first, let number = marker.number,
              number != 1, marker.column == key.column, marker.quoteDepth == key.quoteDepth,
              markerText(marker, of: item).last == markerText(key, of: neighbor).last else {
            return nil
        }
        return item
    }

    /// The first line after `line` marked short of `marker`'s text; nil at text that ends `marker`'s list.
    private static func nextMarked(after line: SourceLine, under marker: SourceLinePrefixes.Marker, in lines: SourceLines) -> SourceLine? {
        var current = line
        var separated = false
        for _ in 0..<listScanLimit {
            guard let next = lines.next(after: current), next.kind == .prose else {
                return nil
            }
            let indentation = indentation(of: next, quoteDepth: marker.quoteDepth)
            if !next.prefixes.markers.isEmpty, indentation < marker.contentColumn {
                return next
            }
            if next.isBlank {
                separated = true
            } else if indentation < (separated ? marker.contentColumn : marker.column) {
                // Past a blank line, text short of the item's own is its parent's paragraph, which ends the list.
                return nil
            }
            current = next
        }
        return nil
    }
}
