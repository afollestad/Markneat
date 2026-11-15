import Foundation

/// Reads a line's container prefixes as cmark-gfm strips them: an item's content indent, or its marker opening on the
/// line; a quote's `>`, with the up to three spaces before it and the one after it belonging to the marker (`>>`,
/// `   > b`). The writer measures what's left past them against an item's text, which kept prefixes written other ways
/// than continuation lines are (`Writer.kept`) would otherwise put off.
struct LinePrefixMeter {
    private let line: ArraySlice<UInt8>
    private(set) var index: Int
    /// The columns of whitespace and markers read so far; across a quote, a count the writer only takes differences of
    /// within the containers past it.
    private(set) var column = 0
    /// The line's own column, which a tab's width depends on.
    private var actual = 0
    /// Columns of a tab already read past but not yet taken (cmark-gfm takes a tab partly).
    private var spare = 0

    init(_ line: ArraySlice<UInt8>) {
        self.line = line
        index = line.startIndex
    }

    /// Reads past `frames`, the containers the line is in, outermost first; false when the line doesn't hold them.
    mutating func strip(_ frames: some Collection<ContainerFrame>) -> Bool {
        frames.allSatisfy { strip($0) }
    }

    /// Takes up to `limit` columns of whitespace, and returns how many it took.
    @discardableResult
    mutating func take(_ limit: Int) -> Int {
        var taken = 0
        while taken < limit {
            if spare > 0 {
                let part = min(spare, limit - taken)
                spare -= part
                taken += part
                continue
            }
            guard index < line.endIndex, line[index] == 32 || line[index] == 9 else {
                break
            }
            let width = line[index] == 9 ? 4 - actual % 4 : 1
            actual += width
            spare = width
            index += 1
        }
        column += taken
        return taken
    }

    /// Reads past a list marker (`-`, `1.`) here, with up to three spaces before it, as an item opening on the line.
    /// Returns the marker's width, or nil when there's none.
    mutating func takeMarker() -> Int? {
        let saved = self
        take(3)
        guard spare == 0, let rest = LineClassifier.listMarkerEnd(line[index...]) else {
            self = saved
            return nil
        }
        let width = rest.startIndex - index
        actual += width
        column += width
        index = rest.startIndex
        return width
    }

    /// Reads past a task box (`[ ]`, `[x]`, `[X]`) here; false when there's none.
    mutating func takeBox() -> Bool {
        guard spare == 0, line[index...].count >= 3, line[index] == UInt8(ascii: "["), line[index + 2] == UInt8(ascii: "]"),
              [UInt8(ascii: " "), UInt8(ascii: "x"), UInt8(ascii: "X")].contains(line[index + 1]) else {
            return false
        }
        index += 3
        actual += 3
        column += 3
        return true
    }

    /// Whether nothing but whitespace is left on the line.
    var isAtLineEnd: Bool {
        line[index...].allSatisfy { $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 }
    }

    private mutating func strip(_ frame: ContainerFrame) -> Bool {
        switch frame {
        case .listItem(let item):
            let saved = self
            if take(item.contentIndent) == item.contentIndent {
                return true
            }
            // Not indented that far: the item's marker opens here instead, and its text starts past the spaces after
            // it, as many columns in as the item's indent (which counts any before the marker too).
            self = saved
            guard takeMarker() != nil else {
                return false
            }
            take(item.contentIndent - (column - saved.column))
            return true
        case .quote:
            let saved = self
            take(3)
            guard spare == 0, index < line.endIndex, line[index] == UInt8(ascii: ">") else {
                self = saved
                return false
            }
            actual += 1
            index += 1
            // The space after it is the marker's, a tab's first column of it; the rest is the line's indent.
            take(1)
            return true
        }
    }
}
