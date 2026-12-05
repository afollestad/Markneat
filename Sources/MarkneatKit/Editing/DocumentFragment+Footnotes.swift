import Foundation

extension DocumentFragment {
    /// The notes the copy's markers name, and the notes its notes name in turn, that its leaves don't hold, as their source
    /// (`[^label]: …`, past containers' prefixes) by footnote key (`ReferenceTable.footnoteKey(for:)`), read from the
    /// document it was copied from as it was then (`origin`), for a rich-text copy to write beside its markers; the copy's
    /// Markdown leaves the notes out and keeps its markers as written. None for a fragment read from Markdown or HTML.
    /// Read on asking, not with every copy: it reads each copied block naming a note the copy lacks, which a copy too
    /// large for rich text (or a ⌘D) never needs.
    public func footnoteSources() -> [String: String] {
        origin?.footnoteSources(for: document) ?? [:]
    }
}

extension MarkdownDocument {
    /// The source of each footnote `keys` (`ReferenceTable.footnoteKey(for:)`) name and this document defines, and of
    /// every note those name in turn: `[^label]:` and what it says, past its containers' prefixes, by key. A label's first
    /// definition wins, as for links. A note names whatever defined label it brackets (`InlineParser.namesLabel`), in a
    /// code span too: at worst a copy brings a note it didn't need.
    func footnoteSources(named keys: Set<String>) -> [String: String] {
        var sources: [String: String] = [:]
        var wanted = keys.intersection(references.footnotes)
        while !wanted.isEmpty {
            var named: Set<String> = []
            leaves.forEach(holding: \.definitions) { index, leaf in
                let defined = Set(footnoteLabels(of: leaf).map { ReferenceTable.footnoteKey(for: String(utf8: $0)) })
                guard !defined.isDisjoint(with: wanted) else {
                    return
                }
                for note in FootnoteReader.definitions(in: content(at: index).asText) {
                    let key = ReferenceTable.footnoteKey(for: String(note.label))
                    guard wanted.contains(key), defined.contains(key), sources[key] == nil else {
                        continue
                    }
                    var source = String(note.body.base[note.opening.lowerBound..<note.body.endIndex].drop { $0 == " " })
                    while source.last?.isNewline == true {
                        source.removeLast()
                    }
                    sources[key] = source
                    named.formUnion(Self.footnoteKeys(namedIn: note.body))
                }
            }
            wanted = named.intersection(references.footnotes).subtracting(sources.keys)
        }
        return sources
    }

    /// The footnote keys `text` names in brackets, defined or not.
    static func footnoteKeys(namedIn text: Substring) -> Set<String> {
        var keys: Set<String> = []
        _ = InlineParser.namesLabel(in: Array(text.utf8)) { label in
            if label.hasPrefix("^") {
                keys.insert(label)
            }
            return false
        }
        return keys
    }

    /// The notes `fragment`, copied from this document, needs and doesn't hold (`DocumentFragment.footnoteSources()`): those its
    /// markers and notes name. A copy of every note (⌘A) needs none, and reads no leaf's content to tell. A note the copy
    /// starts partway into defines nothing there, but what it names counts: pasted, its text reads as a paragraph.
    func footnoteSources(for fragment: MarkdownDocument) -> [String: String] {
        guard !references.footnotes.isEmpty else {
            return [:]
        }
        var held: Set<String> = []
        var notes: [Int] = []
        fragment.leaves.forEach(holding: \.definitions) { index, leaf in
            let labels = fragment.footnoteLabels(of: leaf)
            held.formUnion(labels.map { ReferenceTable.footnoteKey(for: String(utf8: $0)) })
            if !labels.isEmpty || leaf.kind == .raw(.footnoteDefinition) {
                notes.append(index)
            }
        }
        let missing = references.footnotes.subtracting(held)
        guard !missing.isEmpty else {
            return [:]
        }
        var named = notes.reduce(into: Set<String>()) { $0.formUnion(Self.footnoteKeys(namedIn: fragment.content(at: $1).asText[...])) }
        for index in fragment.leaves.indices where fragment.namesFootnote(missing, in: fragment.leaves[index], words: nil) {
            named.formUnion(fragment.content(at: index).footnoteKeys)
        }
        return footnoteSources(named: named.subtracting(held)).filter { !held.contains($0.key) }
    }
}

extension LeafContent {
    /// The keys of the footnotes its markers name.
    var footnoteKeys: Set<String> {
        switch self {
        case .inline(let inline):
            inline.footnoteKeys
        case .cells(let cells):
            cells.reduce(into: []) { $0.formUnion($1.footnoteKeys) }
        default:
            []
        }
    }
}

extension InlineContent {
    /// The keys of the footnotes its markers name.
    var footnoteKeys: Set<String> {
        Set(spans.compactMap { span in
            if case .footnoteReference(let label) = span.style {
                return ReferenceTable.footnoteKey(for: label)
            }
            return nil
        })
    }
}
