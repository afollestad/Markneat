import Foundation

/// One leaf block of a document: a paragraph, heading, code block, table row, and so on, with the containers it sits
/// in. Leaves are the editor's blocks.
///
/// A leaf the user hasn't changed points at its original bytes (`body` and `trivia` are `.source` ranges in the
/// document's `SourceBuffer`) and is written back verbatim. An edited leaf holds its new content until the next save.
public struct Leaf: Sendable, BTreeElement {
    public let id: BlockID
    public var kind: LeafKind
    public var containers: ContainerPath
    /// The bytes between the previous leaf and this one: blank lines, mostly.
    public var trivia: LeafText
    public var body: LeafBody
    public var summary: LeafSummary

    /// What the leaf adds to the document's B-tree: its text, and the list items and lists it's in.
    public var treeSummary: LeafTreeSummary {
        LeafTreeSummary(content: summary, lists: ListRuns(containers), of: self)
    }

    public static func add(_ leaf: Leaf, to summary: inout LeafTreeSummary) {
        summary.content += leaf.summary
        summary.lists.add(leaf.containers)
        summary.definitions += leaf.isDefinition ? 1 : 0
        summary.edited += leaf.isEdited ? 1 : 0
    }

    /// A link or footnote definition, which `MarkdownDocument.definitionsChanged(readingLinks:readingFootnotes:)` reads.
    var isDefinition: Bool {
        kind.isDefinition
    }

    var isEdited: Bool {
        if case .edited = body {
            return true
        }
        return false
    }

    public init(id: BlockID, kind: LeafKind, containers: ContainerPath, trivia: LeafText, body: LeafBody, summary: LeafSummary) {
        self.id = id
        self.kind = kind
        self.containers = containers
        self.trivia = trivia
        self.body = body
        self.summary = summary
    }

    /// Whether saving must regenerate this leaf's bytes (or its trivia) rather than copy them. Saving re-baselines the
    /// document on what it wrote, which makes every leaf clean again.
    public var isDirty: Bool {
        if case .automatic = trivia {
            return true
        }
        switch body {
        case .source:
            return false
        case .moved, .edited:
            return true
        }
    }
}

/// Bytes that are either still in the document's original buffer or held directly.
public enum LeafText: Sendable, Hashable {
    case source(Range<Int>)
    case literal([UInt8])
    /// Not decided yet: the serializer picks the separator a new leaf needs (`TriviaPolicy`).
    case automatic

    public static let none = LeafText.literal([])
}

public enum LeafBody: Sendable {
    /// Whole source lines, container prefixes and line endings included; `ContentExtractor` finds the content in them.
    case source(Range<Int>)
    /// Source lines whose content is unchanged but whose containers changed (a move, a checked task box, a renumbered
    /// item). Saving keeps what follows each line's prefixes, which were written for `prefixedFor`, and writes the
    /// leaf's current prefixes before it.
    case moved(Range<Int>, prefixedFor: ContainerPath)
    case edited(EditedBody)
}

/// Content that replaced a leaf's original bytes. A class, so a `Leaf` stays small in the B-tree.
public final class EditedBody: Sendable {
    public let content: LeafContent
    /// The container prefixes the leaf's lines were written with before it was edited, which saving writes its lines
    /// with again while its containers stay as they were (a tab-indented nested item stays tab-indented).
    public let prefixes: LinePrefixes?
    /// A table row's cells past its table's columns, as written: GFM shows none of them and nothing edits them, but
    /// they're the file's, so the row writes them again after its own (read once, at the first edit).
    public let hiddenCells: [String]
    /// The containers the file wrote the leaf's lines in, of any kind: while the leaf's are still that path, edits
    /// changed its text alone (`Writer.changedBeyondTyping(_:)`). `nil` for a leaf an edit put in place.
    let writtenIn: ContainerPath?
    /// The range of the file's bytes the leaf was read from, in `writtenIn`: what the block after a note read under before any edit
    /// (`separateFromDefinition`). `nil` for a leaf an edit put in place.
    let writtenAt: Range<Int>?

    public convenience init(content: LeafContent, prefixes: LinePrefixes? = nil, hiddenCells: [String] = []) {
        self.init(content: content, prefixes: prefixes, hiddenCells: hiddenCells, writtenIn: nil, writtenAt: nil)
    }

    init(content: LeafContent, prefixes: LinePrefixes?, hiddenCells: [String], writtenIn: ContainerPath?, writtenAt: Range<Int>?) {
        self.content = content
        self.prefixes = prefixes
        self.hiddenCells = hiddenCells
        self.writtenIn = writtenIn
        self.writtenAt = writtenAt
    }
}

/// The bytes before the text on a leaf's first line and on a later one (its container prefixes and the indentation
/// before its text), as written for `containers`.
public struct LinePrefixes: Sendable, Hashable {
    let containers: ContainerPath
    let first: [UInt8]
    let continuation: [UInt8]?

    /// The prefixes of the lines in `range` of `source`, written for `containers`; `nil` where a prefix splits a tab, whose
    /// columns couldn't be kept, or the first line is lazy, its missing prefix holding only right after the text it
    /// continued.
    static func read(_ range: Range<Int>, containers: ContainerPath, in source: SourceBuffer) -> LinePrefixes? {
        let extractor = ContentExtractor(source: source)
        var line = source.line(containing: range.lowerBound)
        var first: [UInt8]?
        var continuation: [UInt8]?
        while line < source.lineCount, source.lineStarts[line] < range.upperBound, continuation == nil {
            let lineRange = source.lineRange(line)
            let cursor = extractor.stripContainers(lineRange, containers: containers, isFirstLine: first == nil)
            let rest = cursor.rest
            guard rest.padding == 0 else {
                return nil
            }
            var start = rest.range.lowerBound
            while start < rest.range.upperBound, source.bytes[start] == 32 || source.bytes[start] == 9 {
                start += 1
            }
            let prefix = Array(source.bytes[lineRange.lowerBound..<start])
            if first == nil {
                // With no text on it (an empty item's marker), the line says nothing of where text goes.
                guard start < rest.range.upperBound, !cursor.isLazy else {
                    return nil
                }
                first = prefix
            } else if !cursor.isLazy, start < rest.range.upperBound {
                continuation = prefix
            }
            line += 1
        }
        return first.map { LinePrefixes(containers: containers, first: $0, continuation: continuation) }
    }
}

/// A leaf's editable content.
public enum LeafContent: Sendable, Hashable {
    /// Paragraphs and headings.
    case inline(InlineContent)
    /// Code, raw, HTML, and front matter blocks: their text without container prefixes, and a code block's without its
    /// fences (front matter keeps its `---` lines).
    case text(String)
    /// A table's header or body row.
    case cells([InlineContent])
    /// Thematic breaks, table delimiter rows, and empty containers.
    case none
}

/// What a leaf's text contributes to its document's totals (`LeafTreeSummary`).
public struct LeafSummary: BTreeSummary {
    /// The leaf's display text length in UTF-16 code units, for document-wide offsets (find, accessibility).
    public var displayLength: Int
    public var words: Int
    /// The line feeds and U+2028s inside the leaf's display text (a code block's lines, a paragraph's hard breaks, and
    /// any its text holds as characters), each a line break where it shows, so VoiceOver's line numbers add up across the
    /// document's B-tree (`DocumentText`).
    public var breaks: Int

    public init(displayLength: Int, words: Int, breaks: Int = 0) {
        self.displayLength = displayLength
        self.words = words
        self.breaks = breaks
    }

    public static let zero = LeafSummary(displayLength: 0, words: 0)

    public static func + (lhs: LeafSummary, rhs: LeafSummary) -> LeafSummary {
        LeafSummary(displayLength: lhs.displayLength + rhs.displayLength, words: lhs.words + rhs.words, breaks: lhs.breaks + rhs.breaks)
    }
}
