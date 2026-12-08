import Foundation

/// The containers a leaf sits in, outermost first: block quotes and list items.
///
/// Leaves of the same list item share one path instance, so a million-block document doesn't store a million copies
/// of the same chain. A container's identity (`id`) is what groups leaves into one quote or item.
public final class ContainerPath: Sendable, Hashable, CustomStringConvertible {
    public let frames: [ContainerFrame]

    public init(_ frames: [ContainerFrame]) {
        self.frames = frames
    }

    public static let root = ContainerPath([])
    /// The most containers a parsed leaf sits in: the walk recurses per container, and a task thread's 512 KB stack
    /// runs out at about 75 in debug builds. Anything deeper is one raw leaf.
    public static let maximumDepth = 32

    public var isEmpty: Bool { frames.isEmpty }
    public var depth: Int { frames.count }
    /// The innermost list item, if the leaf is in a list.
    public var listItem: ListItemFrame? {
        frames.reversed().lazy.compactMap { frame -> ListItemFrame? in
            if case .listItem(let item) = frame {
                return item
            }
            return nil
        }.first
    }

    public static func == (lhs: ContainerPath, rhs: ContainerPath) -> Bool {
        lhs === rhs || lhs.frames == rhs.frames
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(frames)
    }

    public var description: String {
        frames.map(\.description).joined(separator: " › ")
    }

    /// This path with `frame` appended.
    public func appending(_ frame: ContainerFrame) -> ContainerPath {
        ContainerPath(frames + [frame])
    }
}

public enum ContainerFrame: Sendable, Hashable, CustomStringConvertible {
    case quote(id: UInt64)
    case listItem(ListItemFrame)

    public var id: UInt64 {
        switch self {
        case .quote(let id):
            id
        case .listItem(let item):
            item.itemID
        }
    }

    public var description: String {
        switch self {
        case .quote:
            ">"
        case .listItem(let item):
            item.marker.description
        }
    }
}

/// One list item and the list it belongs to.
public struct ListItemFrame: Sendable, Hashable {
    /// Groups the leaves of one item.
    public let itemID: UInt64
    /// Groups the items of one list.
    public let listID: UInt64
    public var marker: ListMarker
    /// `nil` for a plain item; whether a task item's box is checked otherwise.
    public var task: Bool?
    /// Visual columns (tabs stop every 4) from the parent container's content to this item's content: what
    /// continuation lines must be indented by, and what the marker and its spaces span on the item's first line.
    public var contentIndent: Int
    /// Whether the list is tight (no blank lines between items), which decides the blank lines new items get.
    public var isTight: Bool
    /// Whether the marker sits alone on the line before the item's content (`-` then `  text`). That line belongs to
    /// the trivia before the item's first leaf, which so mustn't write the marker again.
    public var opensOnOwnLine: Bool

    public init(itemID: UInt64, listID: UInt64, marker: ListMarker, task: Bool?, contentIndent: Int, isTight: Bool, opensOnOwnLine: Bool = false) {
        self.itemID = itemID
        self.listID = listID
        self.marker = marker
        self.task = task
        self.contentIndent = contentIndent
        self.isTight = isTight
        self.opensOnOwnLine = opensOnOwnLine
    }
}

extension ListItemFrame {
    /// A new item in this one's list, right after it: the same marker kind (the next number, in an ordered list) and
    /// indent, widened when the number grows a digit (`9.` to `10.`) so the content still clears the marker.
    func nextSibling(itemID: UInt64, task: Bool?) -> ListItemFrame {
        var next = marker
        if case let .ordered(start, number, delimiter) = marker {
            next = .ordered(start: start, number: number + 1, delimiter: delimiter)
        }
        let indent = contentIndent + ContainerPrefixes.width(of: next) - ContainerPrefixes.width(of: marker)
        return ListItemFrame(itemID: itemID, listID: listID, marker: next, task: task, contentIndent: indent, isTight: isTight)
    }

    /// This item under new identities, as a paste into another document gives it.
    func reidentified(itemID: UInt64, listID: UInt64) -> ListItemFrame {
        ListItemFrame(
            itemID: itemID,
            listID: listID,
            marker: marker,
            task: task,
            contentIndent: contentIndent,
            isTight: isTight,
            opensOnOwnLine: opensOnOwnLine
        )
    }
}

public enum ListMarker: Sendable, Hashable, CustomStringConvertible {
    /// `-`, `*`, or `+`.
    case bullet(UInt8)
    /// The list's start number, this item's number as written, and its delimiter (`.` or `)`).
    case ordered(start: Int, number: Int, delimiter: UInt8)

    public var isOrdered: Bool {
        if case .ordered = self {
            return true
        }
        return false
    }

    public var description: String {
        switch self {
        case .bullet(let character):
            String(UnicodeScalar(character))
        case let .ordered(_, number, delimiter):
            "\(number)\(UnicodeScalar(delimiter))"
        }
    }
}
