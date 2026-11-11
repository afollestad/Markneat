import Foundation

/// Identifies one block of a document for its whole lifetime, across edits, moves, and saves, so views, undo, and
/// selections can refer to it.
public struct BlockID: Hashable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public static func < (lhs: BlockID, rhs: BlockID) -> Bool { lhs.rawValue < rhs.rawValue }
    public var description: String { "#\(rawValue)" }
}

/// What a leaf block is. Containers (quotes, list items) aren't kinds: they're the leaf's `ContainerPath`.
public enum LeafKind: Sendable, Hashable {
    case paragraph
    case heading(level: Int, style: HeadingStyle)
    case code(CodeStyle)
    case thematicBreak
    case tableRow(TableRowInfo)
    /// An HTML block, kept as its source.
    case htmlBlock
    /// Source the editor shows and edits as text without interpreting it, such as a reference or footnote definition.
    case raw(RawReason)
    case frontMatter
    /// A container with nothing in it, such as `- ` or a bare `>`, so the caret has a block to sit in.
    case empty
}

public enum HeadingStyle: Sendable, Hashable {
    /// `# Heading`, recording whether the source closes it with trailing `#`s.
    case atx(closed: Bool)
    /// A heading underlined with `===` or `---`.
    case setext
}

public enum CodeStyle: Sendable, Hashable {
    /// A fenced block: the fence character and length, and the info string (whose first word is the language).
    case fenced(character: UInt8, length: Int, info: String)
    case indented

    public var language: String? {
        guard case .fenced(_, _, let info) = self else {
            return nil
        }
        let word = info.split(separator: " ", maxSplits: 1).first.map(String.init)
        return word?.isEmpty == false ? word : nil
    }
}

public enum RawReason: Sendable, Hashable {
    case referenceDefinition
    case footnoteDefinition
    /// Bytes no parsed block claimed, kept so the document still round-trips.
    case unclaimed
    /// A construct the editor deliberately doesn't render, such as a table with merged cells.
    case unsupported
}

/// One row of a GFM table. Every row of a table shares its `TableShape`.
public struct TableRowInfo: Sendable, Hashable {
    public enum Role: Sendable, Hashable {
        case header
        case delimiter
        case body
    }

    public let table: TableShape
    public var role: Role

    public init(table: TableShape, role: Role) {
        self.table = table
        self.role = role
    }
}

/// A table's identity and column alignments.
public final class TableShape: Sendable, Hashable {
    public enum Alignment: Sendable, Hashable {
        case none
        case left
        case center
        case right
    }

    public let id: UInt64
    public let alignments: [Alignment]

    public init(id: UInt64, alignments: [Alignment]) {
        self.id = id
        self.alignments = alignments
    }

    public static func == (lhs: TableShape, rhs: TableShape) -> Bool {
        lhs.id == rhs.id && lhs.alignments == rhs.alignments
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
