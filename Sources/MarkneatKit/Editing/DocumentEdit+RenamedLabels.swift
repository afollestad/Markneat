import Foundation

/// Find's Replace renaming a definition's label, with the references to it following: find never reaches their labels
/// (a marker shows as one U+FFFC, a reference link only its text), which would otherwise stop resolving.
extension MarkdownDocument {
    /// Makes each leaf's `edits` (`replaceText(_:ofLeaf:)`), reading the definitions once after all of them, and
    /// relabels the footnote markers, the `[^label]` text in notes, and the reference links and images that name a label
    /// the edits renamed. A label is renamed only where no definition is left with the old one, none had the new one
    /// before, and every definition of it took the same new one: merged into another note, or split two ways, its
    /// references are left to stop resolving, as they show. Returns the leaves relabelled.
    @discardableResult
    public mutating func replaceFoundText(_ byLeaf: [(leaf: Int, edits: [(range: Range<Int>, string: String)])]) -> [Int] {
        let before = references
        return readingDefinitionsOnce { document in
            var notes: [LabelRename] = []
            var links: [LabelRename] = []
            for block in byLeaf {
                let leaf = document.leaves[block.leaf]
                guard leaf.isDefinition else {
                    document.replaceText(block.edits, ofLeaf: block.leaf)
                    continue
                }
                let notesBefore = document.footnoteLabels(of: leaf).map { String(utf8: $0) }
                let linksBefore = document.linkLabels(of: leaf)
                document.replaceText(block.edits, ofLeaf: block.leaf)
                let now = document.leaves[block.leaf]
                let notesAfter = document.footnoteLabels(of: now).map { String(utf8: $0) }
                notes += LabelRename.pairing(notesBefore, notesAfter, keyed: ReferenceTable.footnoteKey)
                links += LabelRename.pairing(linksBefore, document.linkLabels(of: now), keyed: ReferenceTable.normalize)
            }
            guard !notes.isEmpty || !links.isEmpty else {
                return []
            }
            let now = document.readDefinitions()
            // Before the definitions are read again (as `readingDefinitionsOnce` ends), while every leaf still reads its
            // markers and links as the old labels': read after, an untouched leaf's would be text.
            return document.relabel(
                notes: LabelRename.kept(notes, stillDefined: now.footnotes.contains, definedBefore: before.footnotes.contains),
                links: LabelRename.kept(links, stillDefined: { now.definitions[$0] != nil }, definedBefore: { before.definitions[$0] != nil })
            )
        }
    }

    /// `text`, a definition leaf's, with every `[^label]` whose key `renamed` holds written with its new label: the
    /// definitions' own openings and the notes they name. One in code, or escaped, is renamed too, where at worst it
    /// names the note its text meant.
    static func relabelingFootnotes(in text: String, _ renamed: [String: String]) -> String {
        var units = Array(text.utf16)
        for (range, label) in InlineContent.footnoteTexts(in: units).reversed() {
            if let new = renamed[ReferenceTable.footnoteKey(for: label)] {
                units.replaceSubrange((range.lowerBound + 2)..<(range.upperBound - 1), with: Array(new.utf16))
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    /// Relabels what names a note keyed as `notes` holds, or a link keyed as `links` does, with the label it gives;
    /// returns the leaves relabelled. A link's label in a note's text is left as it is.
    private mutating func relabel(notes: [String: String], links: [String: String]) -> [Int] {
        let noteKeys = Set(notes.keys)
        let linkKeys = Set(links.keys)
        let noteWords = LabelWords(noteKeys)
        let linkWords = LabelWords(linkKeys)
        let renamedNote = { (label: String) in notes[ReferenceTable.footnoteKey(for: label)] }
        var updates: [(Int, LeafContent)] = []
        for (index, leaf) in leaves.enumerated() {
            let content: LeafContent
            let relabelled: LeafContent
            if leaf.isDefinition {
                guard !notes.isEmpty, case .text(let text) = self.content(at: index) else {
                    continue
                }
                content = .text(text)
                relabelled = .text(Self.relabelingFootnotes(in: text, notes))
            } else {
                guard !Self.isLongUntouched(leaf), !noteKeys.isEmpty && namesFootnote(noteKeys, in: leaf, words: noteWords)
                    || !linkKeys.isEmpty && names(linkKeys, in: leaf, words: linkWords) else {
                    continue
                }
                content = self.content(at: index)
                relabelled = content.relabelingFootnotes(renamedNote).relabelingLinks(links)
            }
            if relabelled != content {
                updates.append((index, relabelled))
            }
        }
        for (index, content) in updates {
            replaceContent(at: index, with: content, keepingPrefixes: true)
        }
        return updates.map(\.0)
    }

    /// Whether `leaf` is untouched and as long as a paragraph the editor shows as read-only segments only while it stays
    /// so: made edited, it would lay out whole, for seconds. Its references are left to stop resolving.
    private static func isLongUntouched(_ leaf: Leaf) -> Bool {
        switch leaf.body {
        case .source(let range), .moved(let range, _):
            range.count >= MarkdownParser.largeParagraphBytes
        case .edited:
            false
        }
    }
}

extension LeafContent {
    /// This content with each reference link and image whose label's key `renamed` holds naming the new label instead.
    func relabelingLinks(_ renamed: [String: String]) -> LeafContent {
        guard !renamed.isEmpty else {
            return self
        }
        switch self {
        case .inline(let inline):
            return .inline(inline.relabelingLinks(renamed))
        case .cells(let cells):
            return .cells(cells.map { $0.relabelingLinks(renamed) })
        case .text, .none:
            return self
        }
    }
}

private extension InlineContent {
    func relabelingLinks(_ renamed: [String: String]) -> InlineContent {
        var content = self
        var relabelled: [Range<Int>] = []
        for (index, span) in spans.enumerated() {
            guard let label = label(of: span), let new = renamed[ReferenceTable.normalize(label)] else {
                continue
            }
            switch span.style {
            case .link(var link):
                link.form = .reference(label: new)
                content.spans[index].style = .link(link)
                relabelled.append(span.range)
            case .image:
                // Its label is only in its source (`label(of:)`), which writes it.
                if let origin = content.origins.firstIndex(where: { $0.displayRange == span.range }) {
                    content.origins[origin].source = Self.imageSource(content.origins[origin].source, labelled: new)
                }
            default:
                break
            }
        }
        // A run's source still writes the old label, where the content is written as Markdown again.
        content.origins.removeAll { origin in relabelled.contains { $0.overlaps(origin.displayRange) } }
        return content
    }

    /// A reference image's `source` (`![alt][label]`, `![alt][]`, `![alt]`, blanks around it kept) naming `label` in
    /// full, past its alt text as `InlineBuilder.referenceLabel(in:)` finds where that ends.
    static func imageSource(_ source: String, labelled label: String) -> String {
        let isBlank = { (character: Character) in character == " " || character == "\t" }
        let leading = source.prefix(while: isBlank)
        let trailing = String(source.reversed().prefix(while: isBlank))
        var image = source.dropFirst(leading.count).dropLast(trailing.count)
        if image.hasSuffix("[]") {
            image = image.dropLast(2)
        } else if let split = image.range(of: "][", options: .backwards), split.upperBound < image.index(before: image.endIndex) {
            image = image[..<image.index(after: split.lowerBound)]
        }
        return leading + image + "[" + label + "]" + trailing
    }
}

/// A definition's label an edit changed: the old one's key, and the new one as written with its key.
private struct LabelRename {
    let old: String
    let new: String
    let newKey: String

    /// The labels `before` and `after` (a definition leaf's either side of an edit) name differently, paired in order;
    /// none where the edit changed how many it defines, which leaves no telling which became which.
    static func pairing(_ before: [String], _ after: [String], keyed key: (String) -> String) -> [Self] {
        guard before.count == after.count else {
            return []
        }
        return zip(before, after).compactMap { old, new in
            let (oldKey, newKey) = (key(old), key(new))
            return oldKey == newKey ? nil : Self(old: oldKey, new: new, newKey: newKey)
        }
    }

    /// The new label, as written, for each old key renamed as `MarkdownDocument.replaceFoundText(_:)` follows.
    static func kept(_ renames: [Self], stillDefined: (String) -> Bool, definedBefore: (String) -> Bool) -> [String: String] {
        let byNew = Dictionary(grouping: renames, by: \.newKey)
        var kept: [String: String] = [:]
        for (old, ways) in Dictionary(grouping: renames, by: \.old) {
            let rename = ways[0]
            guard Set(ways.map(\.newKey)).count == 1, Set(byNew[rename.newKey, default: []].map(\.old)).count == 1,
                  !stillDefined(old), !definedBefore(rename.newKey) else {
                continue
            }
            kept[old] = rename.new
        }
        return kept
    }
}
