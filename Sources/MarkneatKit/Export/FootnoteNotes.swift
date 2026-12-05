import Foundation

/// A document's footnotes as its outputs show them (an exported page, a copy's HTML and rich text, print): gathered
/// after the text and numbered from 1 by where each is first named, whatever its label and wherever it's written,
/// as GitHub shows them (but for a note only other notes name, which GitHub numbers by where the naming note is
/// written, not shown). The editor shows each where it's written, under its own label.
public struct FootnoteNotes: Sendable {
    public struct Note: Sendable {
        /// Its label as its definition writes it.
        public let label: String
        /// Its place among the notes, from 1: what its markers show.
        public let number: Int
        /// What it says, read as blocks.
        public let blocks: MarkdownDocument
        /// How many markers name it, in the text and in the notes shown: the links back it gets.
        public let references: Int
    }

    /// The notes shown, in order.
    public let notes: [Note]
    /// Each shown note's number by its key (`ReferenceTable.footnoteKey(for:)`).
    private let numbers: [String: Int]

    init(notes: [Note] = []) {
        self.notes = notes
        numbers = Dictionary(notes.map { (ReferenceTable.footnoteKey(for: $0.label), $0.number) }) { first, _ in first }
    }

    /// The number a marker labelled `label` shows; `nil` where no shown note answers to it, and the marker stays
    /// `[^label]`.
    public func number(of label: String) -> Int? {
        numbers[ReferenceTable.footnoteKey(for: label)]
    }
}

extension MarkdownDocument {
    /// The footnotes this document's markers name, numbered by where each is first named: in the text, then in the
    /// notes themselves, in their order, for a note only another note names. With `keepingUnreferenced`, the notes
    /// nothing names follow, as written: a copy of a note alone still pastes it, where a page leaves it out, as GitHub
    /// does. `sources` gives notes this document names but doesn't hold, as their source by key
    /// (`DocumentFragment.footnoteSources()`).
    ///
    /// Each note is read as its blocks on their own (`FootnoteDefinition.blocksAsWritten`), one cmark-gfm would end
    /// sooner too, so nothing a note says is left out of a page.
    public func footnoteNotes(keepingUnreferenced: Bool, sources: [String: String] = [:]) -> FootnoteNotes {
        guard !references.footnotes.isEmpty else {
            return FootnoteNotes()
        }
        var gathering = FootnoteGathering(definitions: footnoteDefinitions(sources: sources))
        for (index, leaf) in leaves.enumerated() where namesFootnote(references.footnotes, in: leaf, words: nil) {
            gathering.name(markersIn: content(at: index))
        }
        var notes: [FootnoteNotes.Note] = []
        var blocks: [MarkdownDocument] = []
        // A note's own markers count too, and may name notes nothing else does.
        while blocks.count < gathering.shown.count || keepingUnreferenced && gathering.showNextUnnamed() {
            let read = gathering.shown[blocks.count].definition.blocksAsWritten(references: references)
            for index in read.leaves.indices {
                gathering.name(markersIn: read.content(at: index))
            }
            blocks.append(read)
        }
        for (index, note) in gathering.shown.enumerated() {
            let references = gathering.counts[note.key, default: 0]
            notes.append(FootnoteNotes.Note(label: String(note.definition.label), number: index + 1, blocks: blocks[index], references: references))
        }
        return FootnoteNotes(notes: notes)
    }

    /// Every footnote this document defines, a label's first definition winning as a link's does, then those of
    /// `sources` it doesn't.
    private func footnoteDefinitions(sources: [String: String]) -> FootnoteDefinitions {
        var found = FootnoteDefinitions()
        leaves.forEach(holding: \.definitions) { index, leaf in
            let defined = Set(footnoteLabels(of: leaf).map { ReferenceTable.footnoteKey(for: String(utf8: $0)) })
            guard !defined.isEmpty else {
                return
            }
            for definition in FootnoteReader.definitions(in: content(at: index).asText) {
                let key = ReferenceTable.footnoteKey(for: String(definition.label))
                if defined.contains(key) {
                    found.add(definition, key: key)
                }
            }
        }
        for (key, source) in sources.sorted(by: { $0.key < $1.key }) {
            if let definition = FootnoteReader.definitions(in: source).first {
                found.add(definition, key: key)
            }
        }
        return found
    }
}

/// The footnotes a document defines, in the order it writes them.
private struct FootnoteDefinitions {
    var byKey: [String: FootnoteDefinition] = [:]
    var order: [String] = []

    mutating func add(_ definition: FootnoteDefinition, key: String) {
        guard byKey[key] == nil else {
            return
        }
        byKey[key] = definition
        order.append(key)
    }
}

/// Numbers footnotes as their markers are met.
private struct FootnoteGathering {
    let definitions: FootnoteDefinitions
    /// The notes shown, in order.
    private(set) var shown: [(key: String, definition: FootnoteDefinition)] = []
    private(set) var counts: [String: Int] = [:]
    private var isShown: Set<String> = []
    private var nextUnnamed = 0

    init(definitions: FootnoteDefinitions) {
        self.definitions = definitions
    }

    mutating func name(markersIn content: LeafContent) {
        for inline in content.inlineParts {
            for span in inline.spans.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
                guard case .footnoteReference(let label) = span.style else {
                    continue
                }
                let key = ReferenceTable.footnoteKey(for: label)
                // A marker a copy brought without its note names nothing here.
                if show(key) {
                    counts[key, default: 0] += 1
                }
            }
        }
    }

    /// Shows the next note, as written, that nothing shown names; `false` when there's none.
    mutating func showNextUnnamed() -> Bool {
        while nextUnnamed < definitions.order.count {
            let key = definitions.order[nextUnnamed]
            nextUnnamed += 1
            if !isShown.contains(key), show(key) {
                return true
            }
        }
        return false
    }

    /// Shows the note `key` names, if it isn't yet; `false` where nothing defines one.
    private mutating func show(_ key: String) -> Bool {
        guard let definition = definitions.byKey[key] else {
            return false
        }
        if isShown.insert(key).inserted {
            shown.append((key, definition))
        }
        return true
    }
}
