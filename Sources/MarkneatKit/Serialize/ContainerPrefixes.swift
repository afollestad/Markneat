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
        for (index, frame) in path.frames.enumerated() {
            switch frame {
            case .quote:
                prefix += Array("> ".utf8)
            case .listItem(let item) where index >= opening:
                prefix += blank && index == path.frames.count - 1 && item.task == nil ? blankMarker(of: item) : marker(of: item)
            case .listItem(let item):
                prefix += repeatElement(UInt8(ascii: " "), count: item.contentIndent)
            }
        }
        return prefix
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

    /// The bytes `marker` writes: its `description`, without formatting a string for it.
    static func bytes(of marker: ListMarker) -> [UInt8] {
        switch marker {
        case .bullet(let character):
            return [character]
        case let .ordered(_, number, delimiter):
            var digits: [UInt8] = []
            var rest = number.magnitude
            repeat {
                digits.append(UInt8(ascii: "0") + UInt8(rest % 10))
                rest /= 10
            } while rest > 0
            if number < 0 {
                digits.append(UInt8(ascii: "-"))
            }
            return digits.reversed() + [delimiter]
        }
    }

    /// An empty item's opening: its marker, with as many of its content indent's columns before it as CommonMark allows,
    /// since nothing comes after it.
    private static func blankMarker(of item: ListItemFrame) -> [UInt8] {
        let before = min(max(item.contentIndent - width(of: item.marker) - 1, 0), 3)
        return repeatElement(UInt8(ascii: " "), count: before) + bytes(of: item.marker)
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
    private static func marker(of item: ListItemFrame) -> [UInt8] {
        let width = width(of: item.marker)
        let after = min(max(item.contentIndent - width, 1), 4)
        var text = repeatElement(UInt8(ascii: " "), count: indent(of: item)) + bytes(of: item.marker)
        text += repeatElement(UInt8(ascii: " "), count: after)
        if let checked = item.task {
            text += Array((checked ? "[x] " : "[ ] ").utf8)
        }
        return text
    }
}
