import Foundation

/// The text quote and list item frames put before a leaf's lines.
enum ContainerPrefixes {
    /// How many outer frames two leaves share: the containers that stay open from one to the next.
    static func sharedDepth(_ lhs: ContainerPath, _ rhs: ContainerPath) -> Int {
        // A loop, not `zip(_:_:).prefix(while:)`, which builds an array: saves call this for every leaf.
        let (left, right) = (lhs.frames, rhs.frames)
        var depth = 0
        while depth < left.count, depth < right.count, left[depth].id == right[depth].id {
            depth += 1
        }
        return depth
    }

    /// The prefix of a leaf's first line, on which `path.frames[opening...]` start: those write their markers. A `blank`
    /// line (an empty item) starts its innermost item blank, which puts the item's content two columns past its marker,
    /// not after the spaces that follow it: the marker moves right instead, so later items with their content where
    /// this one's would be (nested with a tab, or four spaces) stay its siblings.
    static func firstLine(_ path: ContainerPath, opening: Int, blank: Bool = false) -> [UInt8] {
        var prefix: [UInt8] = []
        appendFirstLine(path, opening: opening, blank: blank, to: &prefix)
        return prefix
    }

    /// `firstLine(_:opening:blank:)` written onto `output`, with no array made for it: a save renumbering a long list
    /// writes thousands.
    static func appendFirstLine(_ path: ContainerPath, opening: Int, blank: Bool = false, to output: inout [UInt8]) {
        for (index, frame) in path.frames.enumerated() {
            switch frame {
            case .quote:
                output.append(UInt8(ascii: ">"))
                output.append(UInt8(ascii: " "))
            case .listItem(let item) where index >= opening:
                if blank, index == path.frames.count - 1, item.task == nil {
                    appendBlankMarker(of: item, to: &output)
                } else {
                    appendMarker(of: item, to: &output)
                }
            case .listItem(let item):
                appendSpaces(item.contentIndent, to: &output)
            }
        }
    }

    /// The prefix of every line of a leaf but its first.
    static func continuation(_ path: ContainerPath) -> [UInt8] {
        firstLine(path, opening: path.frames.count)
    }

    /// A blank line inside `path.frames[..<depth]`: just the quote markers that keep those quotes open.
    static func blankLine(_ path: ContainerPath, depth: Int) -> [UInt8] {
        var prefix = continuation(ContainerPath(Array(path.frames.prefix(depth))))
        while prefix.last == UInt8(ascii: " ") {
            prefix.removeLast()
        }
        return prefix
    }

    /// Columns a marker spans: a bullet, or an ordered item's digits and delimiter.
    static func width(of marker: ListMarker) -> Int {
        switch marker {
        case .bullet:
            return 1
        case .ordered(_, let number, _):
            // Counted, not formatted: a save renumbering a long list asks for every item's.
            var digits = number < 0 ? 2 : 1
            var rest = number.magnitude
            while rest >= 10 {
                rest /= 10
                digits += 1
            }
            return digits + 1
        }
    }

    /// Writes `marker`'s `description` onto `output`, without formatting a string for it.
    private static func append(_ marker: ListMarker, to output: inout [UInt8]) {
        switch marker {
        case .bullet(let character):
            output.append(character)
        case let .ordered(_, number, delimiter):
            if number < 0 {
                output.append(UInt8(ascii: "-"))
            }
            let magnitude = number.magnitude
            var place: UInt = 1
            while magnitude / place >= 10 {
                place *= 10
            }
            while place > 0 {
                output.append(UInt8(ascii: "0") + UInt8(magnitude / place % 10))
                place /= 10
            }
            output.append(delimiter)
        }
    }

    private static func appendSpaces(_ count: Int, to output: inout [UInt8]) {
        output.append(contentsOf: repeatElement(UInt8(ascii: " "), count: count))
    }

    /// An empty item's opening: its marker, with as many of its content indent's columns before it as CommonMark allows,
    /// since nothing comes after it.
    private static func appendBlankMarker(of item: ListItemFrame, to output: inout [UInt8]) {
        appendSpaces(min(max(item.contentIndent - width(of: item.marker) - 1, 0), 3), to: &output)
        append(item.marker, to: &output)
    }

    /// Columns `bytes` spans from a line's start, a tab reaching the next multiple of 4.
    static func columns(_ bytes: [UInt8]) -> Int {
        bytes.reduce(0) { column, byte in byte == 9 ? column + 4 - column % 4 : column + 1 }
    }

    /// The columns before an item's marker on a line with its text: what of its content indent more than the 4 spaces
    /// after the marker can't hold.
    static func indent(of item: ListItemFrame) -> Int {
        min(max(item.contentIndent - width(of: item.marker) - 4, 0), 3)
    }

    /// An item's opening: its marker, spaces out to its content indent, and its task box. A content indent that leaves
    /// more than 4 spaces after the marker would turn the content into indented code, so the excess goes before the
    /// marker, where CommonMark allows up to 3.
    private static func appendMarker(of item: ListItemFrame, to output: inout [UInt8]) {
        appendSpaces(indent(of: item), to: &output)
        append(item.marker, to: &output)
        appendSpaces(min(max(item.contentIndent - width(of: item.marker), 1), 4), to: &output)
        if let checked = item.task {
            output.append(contentsOf: (checked ? "[x] " : "[ ] ").utf8)
        }
    }
}
