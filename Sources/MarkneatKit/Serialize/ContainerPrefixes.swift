import Foundation

/// The text quote and list item frames put before a leaf's lines.
enum ContainerPrefixes {
    /// How many outer frames two leaves share: the containers that stay open from one to the next.
    static func sharedDepth(_ lhs: ContainerPath, _ rhs: ContainerPath) -> Int {
        zip(lhs.frames, rhs.frames).prefix { $0.id == $1.id }.count
    }

    /// The prefix of a leaf's first line, on which `path.frames[opening...]` start: those write their markers.
    static func firstLine(_ path: ContainerPath, opening: Int) -> [UInt8] {
        var prefix: [UInt8] = []
        for (index, frame) in path.frames.enumerated() {
            switch frame {
            case .quote:
                prefix += Array("> ".utf8)
            case .listItem(let item) where index >= opening:
                prefix += marker(of: item)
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
            1
        case .ordered(_, let number, _):
            String(number).count + 1
        }
    }

    /// An item's opening: its marker, spaces out to its content indent, and its task box. A content indent that leaves
    /// more than 4 spaces after the marker would turn the content into indented code, so the excess goes before the
    /// marker, where CommonMark allows up to 3.
    private static func marker(of item: ListItemFrame) -> [UInt8] {
        let width = width(of: item.marker)
        let after = min(max(item.contentIndent - width, 1), 4)
        let before = min(max(item.contentIndent - width - after, 0), 3)
        var text = repeatElement(UInt8(ascii: " "), count: before) + Array(item.marker.description.utf8)
        text += repeatElement(UInt8(ascii: " "), count: after)
        if let checked = item.task {
            text += Array((checked ? "[x] " : "[ ] ").utf8)
        }
        return text
    }
}
