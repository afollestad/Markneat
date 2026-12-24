import Foundation

/// A parsed Markdown document: its original bytes and the leaf blocks covering them.
///
/// Concatenating every leaf's trivia and body, then the epilogue, reproduces `source` exactly until something is
/// edited; `MarkdownSerializer` relies on that to write untouched blocks byte for byte.
public struct MarkdownDocument: Sendable {
    public var source: SourceBuffer
    public var leaves: PersistentBTree<Leaf>
    /// Link reference definitions, which inline content resolves `[text][label]` links against.
    public var references: ReferenceTable
    /// Bytes after the last leaf, such as trailing blank lines.
    public var epilogue: LeafText
    /// Ordered lists an edit added items to or took items from since the last save, which saving renumbers
    /// (`ListNumbering`); every other list keeps its numbers as written.
    var restructuredLists: Set<UInt64> = []
    /// The last Return's split, which Backspace or Delete joining it straight back takes back exactly
    /// (`DocumentEdit+Splits.swift`).
    var lastSplit: Split?
    /// Indented code a save wrote fenced where indented code can't be (a blank first or last line, which the file would
    /// read as the gap beside it, or an item opening on its line): an edit makes it indented again, for the next save to
    /// write as it can (`DocumentEdit+FencedCode.swift`).
    var indentedCodeWrittenFenced: Set<BlockID> = []
    /// Inside `readingDefinitionsOnce(_:)`, which reads the definitions again once its edits are made.
    var readingDefinitionsOnce = false
    /// Whether one of those edits may have changed a link's definition, so the read after reads every link's again.
    var linksStale = false
    /// Whether one of those edits may have changed a footnote's label, so the read after reads every note's again.
    var footnotesStale = false
    /// Large paragraphs' and headings' display texts, as the parse read them (`parsedText(of:)`).
    var parsedTexts: [BlockID: ParsedText] = [:]
    /// A very long paragraph's content, parsed before the edit that needs it (`keptContent(of:)`).
    var parsedContent = ParsedContentCache()
    private var nextIdentifier: UInt64

    public init(
        source: SourceBuffer,
        leaves: PersistentBTree<Leaf>,
        references: ReferenceTable,
        epilogue: LeafText,
        nextIdentifier: UInt64
    ) {
        self.source = source
        self.leaves = leaves
        self.references = references
        self.epilogue = epilogue
        self.nextIdentifier = nextIdentifier
    }

    /// This document re-based on `source`, keeping its identifier counter so identifiers stay unique across saves.
    func rebased(source: SourceBuffer, leaves: PersistentBTree<Leaf>, references: ReferenceTable, epilogue: LeafText) -> MarkdownDocument {
        var document = MarkdownDocument(
            source: source,
            leaves: leaves,
            references: references,
            epilogue: epilogue,
            nextIdentifier: nextIdentifier
        )
        document.parsedContent = parsedContent
        return document
    }

    /// Every identifier this document has handed out is below this one.
    var identifierWatermark: UInt64 { nextIdentifier }

    /// A new identifier for a block, quote, list, list item, or table, unique within this document.
    public mutating func makeIdentifier() -> UInt64 {
        defer { nextIdentifier += 1 }
        return nextIdentifier
    }

    public mutating func makeBlockID() -> BlockID {
        BlockID(rawValue: makeIdentifier())
    }

    /// The bytes `text` stands for.
    public func bytes(of text: LeafText) -> ArraySlice<UInt8> {
        switch text {
        case .source(let range):
            source.bytes[range]
        case .literal(let bytes):
            bytes[...]
        case .automatic:
            []
        }
    }
}

/// Link reference definitions by normalized label, and the footnote labels defined.
public struct ReferenceTable: Sendable, Equatable {
    public struct Definition: Sendable, Equatable {
        public var destination: String
        public var title: String?

        public init(destination: String, title: String?) {
            self.destination = destination
            self.title = title
        }
    }

    public private(set) var definitions: [String: Definition] = [:]
    /// The source line of each definition, keyed like `definitions`, so inline parsing can append just the definitions a
    /// block refers to.
    public private(set) var sources: [String: String] = [:]
    /// The footnote labels defined (`[^label]: …`, as `FootnoteReader` reads them), each normalized with its `^` in front
    /// (`footnoteKey(for:)`), as `InlineParser.namesLabel` reads `[^label]`. Labels alone: what a footnote says is read
    /// from its leaf, so typing in one changes nothing here.
    public private(set) var footnotes: Set<String> = []

    public init() {}

    /// Whether it defines no link and no footnote, so no paragraph's text depends on the definitions.
    var isEmpty: Bool {
        definitions.isEmpty && footnotes.isEmpty
    }

    /// Records a definition unless the label is already defined: like CommonMark, the first definition wins.
    public mutating func add(label: String, definition: Definition, source: String) {
        let key = Self.normalize(label)
        guard definitions[key] == nil else {
            return
        }
        definitions[key] = definition
        sources[key] = source
    }

    /// Records parsed definitions, skipping footnotes' (`[^label]`), which cmark (footnotes off) reads as link definitions
    /// where the text after one reads as an address: they define no link (`footnotes` holds footnotes' labels,
    /// `MarkdownDocument.footnoteLabels(of:in:)`).
    mutating func add(_ parsed: [ParsedDefinition]) {
        for definition in parsed {
            if let resolved = definition.definition, !definition.label.hasPrefix("^") {
                add(label: definition.label, definition: resolved, source: String(utf8: definition.source))
            }
        }
    }

    /// Records footnotes' labels as written, between `[^` and `]`.
    mutating func addFootnotes(_ labels: [ArraySlice<UInt8>]) {
        for label in labels {
            footnotes.insert(Self.footnoteKey(for: String(utf8: label)))
        }
    }

    /// Adds footnote labels already keyed (`footnoteKey(for:)`), as another table holds them.
    mutating func addFootnoteKeys(_ keys: Set<String>) {
        footnotes.formUnion(keys)
    }

    /// Takes `other`'s footnote labels as its own, keeping its links' definitions.
    mutating func takeFootnotes(from other: ReferenceTable) {
        footnotes = other.footnotes
    }

    public func definition(for label: String) -> Definition? {
        definitions[Self.normalize(label)]
    }

    /// Whether a footnote's label as written, between `[^` and `]`, is defined.
    public func definesFootnote(_ label: String) -> Bool {
        footnotes.contains(Self.footnoteKey(for: label))
    }

    /// Whether `label` resolves to `link`'s destination and title here, as a link naming it reads its definition: from
    /// its source alone, where `definitions` can hold a title cmark scanned on the line after and then rejected.
    func resolves(_ label: String, as link: LinkSpec) -> Bool {
        let key = Self.normalize(label)
        guard let definition = definitions[key], definition.destination == link.destination else {
            return false
        }
        guard definition.title != link.title else {
            return true
        }
        guard let source = sources[key], let read = CMarkReferences.leadingDefinitions(in: Array(source.utf8)[...]).first?.definition else {
            return false
        }
        return read.destination == link.destination && read.title == link.title
    }

    /// This table with `other`'s definitions of the labels it doesn't define, and every footnote label either defines.
    func filling(from other: ReferenceTable) -> ReferenceTable {
        var table = self
        for (key, definition) in other.definitions where table.definitions[key] == nil {
            table.definitions[key] = definition
            table.sources[key] = other.sources[key]
        }
        table.footnotes.formUnion(other.footnotes)
        return table
    }

    /// The key `footnotes` holds a footnote's label as written under: normalized, with its `^` in front.
    public static func footnoteKey(for label: String) -> String {
        normalize("^" + label)
    }

    /// CommonMark's label matching: case-folded, with runs of whitespace treated as one space, and a NUL as the U+FFFD
    /// cmark reads it as (`CMarkInput`), so a label read from the source matches one cmark parsed.
    public static func normalize(_ label: String) -> String {
        // Literal: by characters, a NUL a combining mark follows would be part of another.
        let read = label.utf8.contains(0) ? label.replacingOccurrences(of: "\u{0}", with: "\u{FFFD}", options: .literal) : label
        return read.split(whereSeparator: \.isWhitespace).joined(separator: " ").folding(options: .caseInsensitive, locale: nil)
    }
}
