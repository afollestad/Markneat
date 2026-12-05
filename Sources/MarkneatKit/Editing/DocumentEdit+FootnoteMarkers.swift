import Foundation

/// Footnote markers as notes come to be defined or stop being. An untouched leaf reads its markers through
/// `references.footnotes` by itself (`InlineParser`), so only its measures follow; an edited one holds its markers, or
/// the `[^label]` text that would be one, and is converted, as the file will read it once saved.
extension MarkdownDocument {
    /// Brings the leaves naming a footnote label whose `[^label]` may read as a marker otherwise than under `before` up to
    /// date (`ReferenceTable.footnotes(changedFrom:)`).
    mutating func followFootnotes(from before: ReferenceTable) {
        let flipped = references.footnotes(changedFrom: before)
        guard !flipped.isEmpty else {
            return
        }
        let words = LabelWords(flipped)
        // Where a link takes a key on either side, `[ ^x]` names it too (`remeasureFootnoteReferences`).
        let pastBlanks = flipped.contains { references.definitions[$0] != nil || before.definitions[$0] != nil }
        var updates: [(Int, Leaf)] = []
        for (index, leaf) in leaves.enumerated() {
            if let followed = following(flipped, in: leaf, words: words, openerPastBlanks: pastBlanks) {
                updates.append((index, followed))
            }
        }
        for (index, leaf) in updates {
            leaves[index] = leaf
        }
    }

    /// Measures again, as their content reads now, the untouched leaves that show a marker: the walk measured them before
    /// the footnotes were read, which can be defined after their references (`MarkdownParser`). Leaves naming a `^` key
    /// past blanks or a line ending (`[ ^x]`, `[\n^x]`) too: the walk, reading a note's definition as a link's, measured
    /// that as a link, and a link's definition taking the key (`[ ^x]: /u`) as one the note's leaves unresolved. Skipped
    /// when no such key is defined. It must take in every leaf `InlineParser.namesFootnote(in:references:)` reads with
    /// footnotes on, or their summaries aren't their content's.
    /// Each leaf's text is read again, so the leaves are measured on every core, a slice each, as the parse walks its chunks;
    /// `false`, nothing measured, once `stop` is set, which each slice checks as it goes.
    @discardableResult
    mutating func remeasureFootnoteReferences(stop: ParseStop? = nil) -> Bool {
        let linked = references.definitions.keys.filter { $0.hasPrefix("^") }
        let defined = references.footnotes.union(linked)
        guard !defined.isEmpty else {
            return true
        }
        let words = LabelWords(defined)
        let document = self
        let slice = 1_024
        let results = RemeasuredLeaves()
        DispatchQueue.concurrentPerform(iterations: (document.leaves.count + slice - 1) / slice) { part in
            var updates: [(Int, Leaf)] = []
            for index in (part * slice)..<min(document.leaves.count, (part + 1) * slice) {
                guard index % 64 != 0 || stop?.isSet != true else {
                    return
                }
                let leaf = document.leaves[index]
                if !leaf.isEdited, let followed = document.following(defined, in: leaf, words: words, openerPastBlanks: true) {
                    updates.append((index, followed))
                }
            }
            results.add(updates)
        }
        guard stop?.isSet != true else {
            return false
        }
        let measured = results.all
        // Each leaf set copies its path through the tree: past a few, one tree built anew is far cheaper.
        if measured.count > leaves.count / 16 {
            var all = Array(leaves)
            for (index, leaf) in measured {
                all[index] = leaf
            }
            leaves = PersistentBTree(all)
        } else {
            for (index, leaf) in measured {
                leaves[index] = leaf
            }
        }
        return true
    }

    /// `leaf` brought up to date with footnotes `keys` defined or undefined, or `nil` when that changes nothing it holds.
    /// `words` are `keys`' (`LabelWords`), which an ASCII leaf must hold to name one; `openerPastBlanks` takes `[ ^`
    /// for a reference's opening too (`holdsFootnoteOpener(_:pastBlanks:)`).
    private func following(_ keys: Set<String>, in leaf: Leaf, words: LabelWords?, openerPastBlanks: Bool = false) -> Leaf? {
        switch leaf.body {
        case .source, .moved:
            guard mayShowMarker(for: keys, in: leaf, words: words, openerPastBlanks: openerPastBlanks) else {
                return nil
            }
            let summary = LeafContentReader.summary(of: leaf, in: self)
            guard summary != leaf.summary else {
                return nil
            }
            var leaf = leaf
            leaf.summary = summary
            return leaf
        case .edited(let edited):
            guard edited.content.mayNameFootnote(keys, words: words) else {
                return nil
            }
            let content = edited.content.followingFootnotes(keys, in: references)
            guard content != edited.content else {
                return nil
            }
            var leaf = leaf
            leaf.summary = Self.summary(of: content)
            leaf.body = .edited(EditedBody(
                content: content,
                prefixes: edited.prefixes,
                hiddenCells: edited.hiddenCells,
                writtenIn: edited.writtenIn,
                writtenAt: edited.writtenAt
            ))
            return leaf
        }
    }

    /// Whether `leaf` may show differently once footnote `keys` are defined or undefined
    /// (`ReferenceTable.footnotes(changedFrom:)`): an untouched one names one of them in a `[^label]` (`words`, when
    /// given, being theirs), an edited one holds a marker or `[^label]` text naming one.
    func namesFootnote(_ keys: Set<String>, in leaf: Leaf, words: LabelWords?) -> Bool {
        if case .edited(let edited) = leaf.body {
            return edited.content.mayNameFootnote(keys, words: words) && edited.content.namesFootnote(keys)
        }
        return mayShowMarker(for: keys, in: leaf, words: words)
    }

    /// Whether untouched `leaf` names one of footnote `keys` in a `[^label]`, as a marker reads it: only a paragraph,
    /// heading or table row whose bytes hold a `[^` can.
    private func mayShowMarker(for keys: Set<String>, in leaf: Leaf, words: LabelWords?, openerPastBlanks: Bool = false) -> Bool {
        switch leaf.kind {
        case .paragraph, .heading, .tableRow:
            break
        default:
            return false
        }
        let range: Range<Int>
        switch leaf.body {
        case .source(let written), .moved(let written, _):
            range = written
        case .edited:
            return false
        }
        // A row's cells read `\|` as `|` before anything else (GFM), in a label too.
        let isRow = if case .tableRow = leaf.kind { true } else { false }
        let mayName = source.bytes.withUnsafeBufferPointer { all in
            let bytes = UnsafeBufferPointer(rebasing: all[range])
            return Self.holdsFootnoteOpener(bytes, pastBlanks: openerPastBlanks)
                && (!ByteScan(bytes).isPlainASCII || words?.mayBeNamed(in: bytes) ?? true || isRow && Self.holdsEscapedPipe(bytes))
        }
        guard mayName, let text = LeafContentReader.extractedText(of: leaf, in: self) else {
            return false
        }
        return InlineParser.namesLabel(in: isRow ? Self.unescapingPipes(Array(text.utf8)) : Array(text.utf8), where: keys.contains)
    }

    private static func holdsEscapedPipe(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        zip(bytes, bytes.dropFirst()).contains { $0 == UInt8(ascii: "\\") && $1 == UInt8(ascii: "|") }
    }

    /// `bytes` with each `\|` read as `|`, as a row's cells are.
    private static func unescapingPipes(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        for (index, byte) in bytes.enumerated() {
            if byte != UInt8(ascii: "\\") || index + 1 == bytes.count || bytes[index + 1] != UInt8(ascii: "|") {
                result.append(byte)
            }
        }
        return result
    }

    /// Whether `bytes` hold a `[^`, which a footnote reference opens with (no container's prefix comes between), or,
    /// `pastBlanks`, a `[` and blanks, line endings or a quote's `>` before the `^`, as a link's label (`[ ^x]`,
    /// `[\n> ^x]`) may open.
    static func holdsFootnoteOpener(_ bytes: UnsafeBufferPointer<UInt8>, pastBlanks: Bool = false) -> Bool {
        guard let base = bytes.baseAddress, bytes.count > 1 else {
            return false
        }
        var offset = 0
        while offset < bytes.count - 1, let found = memchr(base + offset, Int32(UInt8(ascii: "[")), bytes.count - 1 - offset) {
            var index = UnsafeRawPointer(found) - UnsafeRawPointer(base) + 1
            while pastBlanks, index < bytes.count - 1, bytes[index] == 0x20 || bytes[index] == 0x09 || bytes[index] == 0x0A
                || bytes[index] == 0x0D || bytes[index] == 0x3E {
                index += 1
            }
            if bytes[index] == UInt8(ascii: "^") {
                return true
            }
            offset = index
        }
        return false
    }
}

extension DocumentFragment {
    /// The fragment with its markers read as they will be once pasted into a document whose references are
    /// `destination`: the notes the destination defines, and, `bringingOwn`, those the fragment defines itself (a cell
    /// takes none of its definitions). Its references are the document's it was copied from, whose notes it may not
    /// hold, and a marker naming one would save as text there.
    func settlingFootnotes(into destination: ReferenceTable, bringingOwn: Bool = true) -> DocumentFragment {
        var document = document
        let before = document.references
        if bringingOwn {
            document.readFootnoteLabels()
            document.references.addFootnoteKeys(destination.footnotes)
        } else {
            document.references.takeFootnotes(from: destination)
        }
        // A key the destination's links take (`[ ^x]: /u`) reads as the link there, but as the note before a label no
        // link defines (`[^x][y]`): read with those links' definitions too, as it will be.
        for key in document.references.footnotes where document.references.definition(for: key) == nil {
            if let definition = destination.definitions[key], let source = destination.sources[key] {
                document.references.add(label: key, definition: definition, source: source)
            }
        }
        guard document.references != before else {
            return self
        }
        document.followFootnotes(from: before)
        return DocumentFragment(document: document, trailingBreak: trailingBreak, edges: edges, origin: origin)
    }
}

extension LeafContent {
    /// This content with its footnote markers and `[^label]` text following footnotes `keys`, now defined or undefined
    /// in `references` (`InlineContent.followingFootnotes(_:in:)`).
    func followingFootnotes(_ keys: Set<String>, in references: ReferenceTable) -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.followingFootnotes(keys, in: references))
        case .cells(let cells):
            .cells(cells.map { $0.followingFootnotes(keys, in: references) })
        default:
            self
        }
    }
}

extension LeafContent {
    /// This content with each footnote marker labelled as `label` gives for its own; one it gives none for keeps it.
    func relabelingFootnotes(_ label: (String) -> String?) -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.relabelingFootnotes(label))
        case .cells(let cells):
            .cells(cells.map { $0.relabelingFootnotes(label) })
        case .text, .none:
            self
        }
    }
}

private extension InlineContent {
    func relabelingFootnotes(_ label: (String) -> String?) -> InlineContent {
        var content = self
        var relabelled: [Range<Int>] = []
        for (index, span) in spans.enumerated() {
            if case .footnoteReference(let old) = span.style, let new = label(old), new != old {
                content.spans[index].style = .footnoteReference(label: new)
                relabelled.append(span.range)
            }
        }
        // A run's source still writes the old label, where the content is written as Markdown again.
        content.origins.removeAll { origin in relabelled.contains { $0.overlaps(origin.displayRange) } }
        return content
    }
}

extension ReferenceTable {
    /// The footnote keys whose `[^label]` may read as a marker here or under `old` but not both: a note defined in only
    /// one, or a link's definition (`[ ^x]: /u`), which cmark reads `[^x]` as first, in only one.
    func footnotes(changedFrom old: ReferenceTable) -> Set<String> {
        // Most edits define nothing: tables sharing their storage compare at once.
        guard footnotes != old.footnotes || sources != old.sources else {
            return []
        }
        var candidates = footnotes.symmetricDifference(old.footnotes)
        let links = labels(changedFrom: old)
        candidates.formUnion(links.filter { $0.hasPrefix("^") && (footnotes.contains($0) || old.footnotes.contains($0)) })
        // A key a link's definition takes still reads as a note's where another reference follows it (`[^x][^y]`, no
        // full reference link there): its note coming to be defined or not counts, but not the link's destination.
        return candidates.filter {
            showsMarker(keyed: $0) != old.showsMarker(keyed: $0)
                || footnotes.contains($0) != old.footnotes.contains($0) && (definitions[$0] != nil || old.definitions[$0] != nil)
        }
    }

    /// Whether `[^label]`, its label keyed `key` (`footnoteKey(for:)`), reads as a marker (`InlineContent.showsMarker`).
    private func showsMarker(keyed key: String) -> Bool {
        footnotes.contains(key) && definitions[key] == nil
    }
}

private extension LeafContent {
    func namesFootnote(_ keys: Set<String>) -> Bool {
        switch self {
        case .inline(let inline):
            inline.namesFootnote(keys)
        case .cells(let cells):
            cells.contains { $0.namesFootnote(keys) }
        default:
            false
        }
    }
}

extension InlineContent {
    /// Whether this content holds a marker or `[^label]` text naming one of footnote `keys`.
    func namesFootnote(_ keys: Set<String>) -> Bool {
        let marks = spans.contains { span in
            if case .footnoteReference(let label) = span.style {
                return keys.contains(ReferenceTable.footnoteKey(for: label))
            }
            return false
        }
        return marks || Self.footnoteTexts(in: Array(text.utf16)).contains { keys.contains(ReferenceTable.footnoteKey(for: $0.label)) }
    }

    /// This content with a marker whose label of `keys` is no longer defined back to its `[^label]` text, and that text,
    /// where its label of `keys` is now defined, a marker: as the file will read it, the marker written `[^label]` and the
    /// text left unescaped where a note it names is defined only after (`MarkdownEscaper`). Text only where the file would
    /// read a marker there: under nothing but emphasis and links in brackets, and, where it's an untouched run, written
    /// as shown.
    func followingFootnotes(_ keys: Set<String>, in references: ReferenceTable) -> InlineContent {
        var changes: [MarkerChange] = []
        for span in spans {
            if case .footnoteReference(let label) = span.style, keys.contains(ReferenceTable.footnoteKey(for: label)),
               !Self.showsMarker(label, in: references) {
                changes.append(MarkerChange(range: span.range, label: label, toMarker: false))
            }
        }
        let units = Array(text.utf16)
        // Runs kept as written whose source doesn't tell which of their `[^label]` texts it writes unescaped: written
        // afresh instead, which escapes them all.
        var unsure: Set<Range<Int>> = []
        if units.contains(UInt16(UInt8(ascii: "^"))) {
            var counts = WrittenCounts()
            for (range, label) in Self.footnoteTexts(in: units) where keys.contains(ReferenceTable.footnoteKey(for: label))
                && Self.showsMarker(label, in: references) {
                switch reading(range, label: label, in: units, counts: &counts) {
                case .marker:
                    changes.append(MarkerChange(range: range, label: label, toMarker: true))
                case .unsure(let origin):
                    unsure.insert(origin)
                case .text:
                    continue
                }
            }
        }
        var content = self
        content.origins.removeAll { unsure.contains($0.displayRange) }
        return content.making(changes.sorted { $0.range.lowerBound < $1.range.lowerBound })
    }

    /// Whether `[^label]` reads as a marker where `references` hold: the note defined, and no link's definition
    /// (`[ ^label]: /u`) taking it first.
    static func showsMarker(_ label: String, in references: ReferenceTable) -> Bool {
        references.definesFootnote(label) && references.definition(for: "^" + label) == nil
    }

    /// Whether `unit` can't be in the label of `[^label]` text that reads as a marker: a bracket or a line break. Typing
    /// (`InputRules`), a note's definedness flipping (`followingFootnotes`), and saving (`MarkdownEscaper`) all read
    /// a label so, or a marker one makes, the save escapes it as text.
    static func endsFootnoteLabel(_ unit: UInt16) -> Bool {
        unit == 0x5B || unit == 0x5D || unit == 0x0A || unit == 0x0D || unit == 0x2028
    }

    /// Each `[^label]` in `units`, the text, and its label (`footnoteTextEnd(in:at:)`).
    static func footnoteTexts(in units: [UInt16]) -> [(range: Range<Int>, label: String)] {
        var found: [(Range<Int>, String)] = []
        var index = 0
        while index + 3 < units.count {
            if let end = footnoteTextEnd(in: units, at: index) {
                found.append((index..<end, String(decoding: units[(index + 2)..<(end - 1)], as: UTF16.self)))
                index = end
            } else {
                index += 1
            }
        }
        return found
    }

    /// Where `[^label]` text starting at `start` of `units` ends, past its `]`: a label of one or more units, none ending
    /// it (`endsFootnoteLabel`); `nil` where there's none. Markers matched with their text (`footnoteTexts(in:)`) and a
    /// place carried past one (`MarkdownDocument.position(of:relinkedFrom:)`) both read it, so the two agree.
    static func footnoteTextEnd(in units: [UInt16], at start: Int) -> Int? {
        guard start + 3 < units.count, units[start] == 0x5B, units[start + 1] == 0x5E else {
            return nil
        }
        var end = start + 2
        while end < units.count, !endsFootnoteLabel(units[end]) {
            end += 1
        }
        return end < units.count && units[end] == 0x5D && end > start + 2 ? end + 1 : nil
    }

    /// How the file reads `[^label]` text at `range` of this content's `units`: no span but emphasis, a bracketed link's
    /// text or HTML's `<code>` (whose text is Markdown's) over it, each over all of it, or it's text. In a run kept as
    /// written, a marker where the run's source writes each such text of the label unescaped, text where it writes none
    /// so; `unsure` where it writes some escaped (`\[^n]`, `&#91;^n]`), which of them isn't told by counting.
    /// `counts` keeps what each run's text and source hold of a label, counted once for all its texts.
    private func reading(_ range: Range<Int>, label: String, in units: [UInt16], counts: inout WrittenCounts) -> MarkerReading {
        for span in spans where span.range.overlaps(range) {
            guard span.range.lowerBound <= range.lowerBound, span.range.upperBound >= range.upperBound else {
                return .text
            }
            switch span.style {
            case .strong, .emphasis, .strikethrough, .underline, .code(backticks: 0):
                continue
            case .link(let link) where link.form != .autolink:
                continue
            default:
                return .text
            }
        }
        guard let origin = origins.first(where: { $0.displayRange.overlaps(range) }) else {
            return .marker
        }
        guard origin.displayRange.lowerBound <= range.lowerBound, origin.displayRange.upperBound >= range.upperBound else {
            return .text
        }
        let key = WrittenCounts.Key(run: origin.displayRange, label: label)
        let (shown, unescaped) = counts.values[key] ?? (
            Self.footnoteTexts(in: Array(units[origin.displayRange])).count { $0.label == label },
            Self.unescapedCount(of: InlineSerializer.footnoteReference(label), in: origin.source)
        )
        counts.values[key] = (shown, unescaped)
        return unescaped == 0 ? .text : unescaped == shown ? .marker : .unsure(origin.displayRange)
    }

    /// How many times `source` writes `written` with its `[` not escaped: after an even run of backslashes.
    private static func unescapedCount(of written: String, in source: String) -> Int {
        var count = 0
        var search = source[...]
        while let found = search.range(of: written) {
            let backslashes = source[..<found.lowerBound].reversed().prefix { $0 == "\\" }.count
            count += backslashes.isMultiple(of: 2) ? 1 : 0
            search = search[found.upperBound...]
        }
        return count
    }
}

/// How `[^label]` text reads in a file (`InlineContent.reading(_:label:in:counts:)`).
private enum MarkerReading {
    case text
    case marker
    /// A run kept as written, by its display range, whose source doesn't tell.
    case unsure(Range<Int>)
}

/// How many `[^label]` texts a run kept as written shows, and how many its source writes unescaped, by run and label.
private struct WrittenCounts {
    struct Key: Hashable {
        let run: Range<Int>
        let label: String
    }

    var values: [Key: (shown: Int, unescaped: Int)] = [:]
}

/// Collects the leaves each slice measured again (`remeasureFootnoteReferences(stop:)`) from `concurrentPerform`.
private final class RemeasuredLeaves: @unchecked Sendable {
    private let lock = NSLock()
    private var leaves: [(Int, Leaf)] = []

    func add(_ measured: [(Int, Leaf)]) {
        lock.withLock { leaves += measured }
    }

    var all: [(Int, Leaf)] {
        lock.withLock { leaves }
    }
}
