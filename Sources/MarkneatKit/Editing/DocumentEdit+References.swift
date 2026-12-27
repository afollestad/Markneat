import Foundation

/// Link reference definitions and footnote labels as edits change them. `references` is read at parse; an edit to a
/// definition leaf (its label, destination or title, a footnote's label, or the leaf added, removed, or read as another
/// sort of definition) reads it again here, so links elsewhere resolve as the file will, and saving doesn't find the
/// definitions changed and parse the whole file again (`Writer.finish`).
extension MarkdownDocument {
    /// Reads `references` again from the definition leaves, as saving reads them back from what it wrote
    /// (`Writer.references(in:)`), and updates the leaves whose links or markers change with it: an untouched leaf's
    /// measures (its content follows `references` by itself), an edited one's reference links and footnote markers
    /// (`followFootnotes(from:)`). Links' definitions are kept as they are unless `readingLinks`, footnote labels unless
    /// `readingFootnotes`: an edit that changes only one sort (typing in a note's label, or in a link's definition) reads
    /// no labels of the other, which with thousands of them took most of each keystroke.
    mutating func definitionsChanged(readingLinks: Bool = true, readingFootnotes: Bool = true) {
        guard !readingDefinitionsOnce else {
            linksStale = linksStale || readingLinks
            footnotesStale = footnotesStale || readingFootnotes
            return
        }
        // Markers follow the notes once links have: a link's definition keeps `[^x]` from reading as one.
        let before = references
        defer { followFootnotes(from: before) }
        guard readingLinks else {
            if readingFootnotes {
                readFootnoteLabels()
            }
            return
        }
        let read = definitionLeaves(readingFootnotes: readingFootnotes)
        let table = read.table
        // Before the return below, which links' changes alone pass (`labels(changedFrom:)`): a note's would be dropped.
        references.takeFootnotes(from: table)
        let changed = table.labels(changedFrom: references)
        guard !changed.isEmpty else {
            return
        }
        // An untouched leaf's measures change only with a label defined on one side and not the other (its brackets
        // then show, or stop showing); a new destination or title changes nothing it shows, so typing one reads no
        // untouched leaf.
        let shown = changed.filter { (table.definitions[$0] == nil) != (references.definitions[$0] == nil) }
        references = table
        var updates: [(Int, Leaf)] = []
        if shown.isEmpty {
            leaves.forEach(holding: \.edited) { index, leaf in
                if leaf.isEdited, let relinked = relinked(leaf, changing: changed, shown: shown, words: nil) {
                    updates.append((index, relinked))
                }
            }
        } else {
            let words = LabelWords(shown)
            for (index, leaf) in leaves.enumerated() {
                if let relinked = relinked(leaf, changing: changed, shown: shown, words: words) {
                    updates.append((index, relinked))
                }
            }
        }
        for (index, leaf) in updates {
            leaves[index] = leaf
        }
        recheckUnfinishedDefinitions(read.unfinished, naming: shown)
    }

    /// Runs `body`, reading the definitions again once, after it, rather than after each edit to one: Replace All over
    /// 2,000 definitions' destinations took 11 s reading them after each. Edits in `body` resolve links through the
    /// definitions as they were before it; the read after brings up to date the edited leaves linking through a label
    /// that changed, as it does after any edit.
    public mutating func readingDefinitionsOnce<Result>(_ body: (inout MarkdownDocument) throws -> Result) rethrows -> Result {
        guard !readingDefinitionsOnce else {
            return try body(&self)
        }
        readingDefinitionsOnce = true
        defer {
            readingDefinitionsOnce = false
            if linksStale || footnotesStale {
                let (readingLinks, readingFootnotes) = (linksStale, footnotesStale)
                (linksStale, footnotesStale) = (false, false)
                definitionsChanged(readingLinks: readingLinks, readingFootnotes: readingFootnotes)
            }
        }
        return try body(&self)
    }

    /// The definitions the leaves hold (the footnote labels `references` holds unless `readingFootnotes`), and the
    /// definition leaves the file may read as a paragraph, whose text a link's label coming to be defined can change: a
    /// link's that defines nothing, or whose definitions a half-typed one ends (`unfinishedRest(of:past:)`), and a
    /// footnote's whose first line doesn't open one (`opensAsFootnote(_:in:)`).
    private func definitionLeaves(readingFootnotes: Bool) -> DefinitionLeaves {
        var read = DefinitionLeaves()
        if !readingFootnotes {
            read.table.takeFootnotes(from: references)
        }
        leaves.forEach(holding: \.definitions) { index, leaf in
            if leaf.kind == .raw(.referenceDefinition) {
                let text = definitionText(of: leaf)
                let found = CMarkReferences.leadingDefinitions(in: text[...])
                read.table.add(found)
                if found.isEmpty || Self.unfinishedRest(of: text, past: found) != nil {
                    read.unfinished.append(index)
                }
            } else if leaf.kind == .raw(.footnoteDefinition), !Self.opensAsFootnote(leaf, in: source) {
                read.unfinished.append(index)
            }
            if readingFootnotes {
                read.table.addFootnotes(footnoteLabels(of: leaf))
            }
        }
        return read
    }

    /// The definitions the leaves hold now, footnote labels and links' alike, whatever `references` holds.
    func readDefinitions() -> ReferenceTable {
        definitionLeaves(readingFootnotes: true).table
    }

    /// The labels, as written, of the links a reference definition leaf defines; none for any other leaf.
    func linkLabels(of leaf: Leaf) -> [String] {
        guard leaf.kind == .raw(.referenceDefinition) else {
            return []
        }
        return CMarkReferences.leadingDefinitions(in: definitionText(of: leaf)[...])
            .filter { $0.definition != nil && !$0.label.hasPrefix("^") }
            .map(\.label)
    }

    /// Marks edited each definition leaf of `candidates` left unfinished that names a label of `labels`, which just came
    /// to be defined or stopped being: saved as the paragraph of its text the file read, it's clean, and the file now
    /// reads a link there or none, which the next save, comparing it again, reads back as the file has it. Links' labels
    /// only: a note coming to be defined or stopping leaves such a leaf's `[^label]` as it read until it's edited or the
    /// file is opened again, as a pass over definitions on every keystroke in a note's label would cost.
    private mutating func recheckUnfinishedDefinitions(_ candidates: [Int], naming labels: Set<String>) {
        guard !labels.isEmpty else {
            return
        }
        for index in candidates {
            let leaf = leaves[index]
            var text = definitionText(of: leaf)
            // A link's reads as none, or as definitions before a half-typed one: only the rest the file reads as a
            // paragraph is read (a blank one names no label).
            if leaf.kind == .raw(.referenceDefinition) {
                text = Self.unfinishedRest(of: text, past: CMarkReferences.leadingDefinitions(in: text[...])).map(Array.init) ?? []
            }
            guard InlineParser.namesLabel(in: text, where: labels.contains) else {
                continue
            }
            // Its text, and so what it defines, stays as it is, so the definitions stay as just read.
            replaceContent(at: index, with: LeafContentReader.content(of: leaf, in: self), keepingPrefixes: true, rereadingDefinitions: false)
        }
    }

    /// What a definition leaf of `kind` holding `content` shows in the file once an edit left it not reading as
    /// definitions (a title half typed, `[a]: /u "ti`): a paragraph of its text, taken literally, past any definitions
    /// it still starts with (a run of them with one half typed, `[1]: /a\n[2]: /b "ti\n[3]: /c`, which read as a block
    /// of their own before it: `startsWithDefinitions(_:)`); `nil` for any other leaf. The model keeps it a definition,
    /// shown as its source and written as it is, so the edit finished makes it one again, where a paragraph's text
    /// would be escaped (`[a\]: /u "title"`). Saving checks that the file reads it as this paragraph (one whose text
    /// reads otherwise, `&amp;` or a `\*`, reads the file again), or, for a note whose blocks then read apart, as those
    /// blocks (`blockKinds(ofDefinition:content:references:)`); exports show it, such a note's blocks too, as one
    /// paragraph. An address in angle brackets shows without them there (`showsTextAsWritten(_:)`), as a link.
    public static func paragraphText(ofUnreadDefinition kind: LeafKind, content: LeafContent) -> InlineContent? {
        guard let text = unreadText(ofDefinition: kind, content: content) else {
            return nil
        }
        // Read with no definitions: a label one defines links, which the save check then finds the file doing.
        let parsed = InlineParser.parse(Array(text), references: ReferenceTable())
        return showsTextAsWritten(parsed) ? parsed : InlineContent(text: String(utf8: text))
    }

    /// Whether `parsed`, a paragraph's content, shows its text as written but for an autolink's angle brackets
    /// (`<http://a>` shows `http://a`) and line breaks, which show as spaces: no style, and no entity or escape whose
    /// run shows other characters.
    static func showsTextAsWritten(_ parsed: InlineContent) -> Bool {
        func isAutolink(_ style: InlineStyle) -> Bool {
            if case .link(let link) = style {
                return link.form == .autolink
            }
            return false
        }
        guard parsed.spans.allSatisfy({ $0.style == .softBreak || isAutolink($0.style) }) else {
            return false
        }
        // Some text gets no origins (`InlineBuilder`: more line endings than breaks), so what it shows can't be told
        // from what's written: it's taken literally, as the file is then compared with.
        guard !parsed.origins.isEmpty else {
            return false
        }
        let units = Array(parsed.text.utf16)
        // By range: a long paragraph has thousands of each, and an origin checked against every span takes minutes.
        let spans = Dictionary(grouping: parsed.spans, by: \.range)
        return parsed.origins.allSatisfy { origin in
            guard origin.displayRange.upperBound <= units.count else {
                return false
            }
            let shown = String(decoding: units[origin.displayRange], as: UTF16.self)
            guard origin.source != shown else {
                return true
            }
            return spans[origin.displayRange, default: []].contains { span in
                span.style == .softBreak || isAutolink(span.style) && origin.source == "<" + shown + ">"
            }
        }
    }

    /// What the file shows for a definition left unfinished (`paragraphText(ofUnreadDefinition:content:)`): its text past
    /// any definitions it starts with as a paragraph, which the save check found reads as that text, but for addresses
    /// GFM links in it.
    public static func paragraph(ofUnreadDefinition content: LeafContent, references: ReferenceTable) -> InlineContent {
        let text = definitionText(of: content.asText)
        let rest = unfinishedRest(of: text, past: CMarkReferences.leadingDefinitions(in: text[...])) ?? text[...]
        return InlineParser.parse(Array(rest), references: references)
    }

    /// Whether a definition left unfinished (`paragraphText(ofUnreadDefinition:content:)`) holding `content` still starts
    /// with definitions, which the file reads as a block before the paragraph of the rest.
    static func startsWithDefinitions(_ content: LeafContent) -> Bool {
        !CMarkReferences.leadingDefinitions(in: definitionText(of: content.asText)[...]).isEmpty
    }

    /// `paragraphText(ofUnreadDefinition:content:)`'s text, as bytes.
    private static func unreadText(ofDefinition kind: LeafKind, content: LeafContent) -> ArraySlice<UInt8>? {
        guard case .raw(let reason) = kind, reason == .referenceDefinition || reason == .footnoteDefinition else {
            return nil
        }
        let text = definitionText(of: content.asText)
        if BlockWalker.startsFootnoteDefinition(text) {
            return nil
        }
        return unfinishedRest(of: text, past: CMarkReferences.leadingDefinitions(in: text[...]))
    }

    /// What of `text`, a definition leaf's as a paragraph's content, the file reads as a paragraph past the definitions
    /// `found` at its start, where an edit left one unfinished: all of it when it starts with none, or the rest from a
    /// line starting as a definition half typed does (`startsAsDefinition(_:)`), as one in a run leaves it (cmark reads
    /// definitions up to the first line that isn't one). `nil` when nothing is left, which reads as no block (one
    /// emptied: saving reads it again), or when the rest is other text typed on lines after them (Return in the block,
    /// `[Note] x`), which a save makes a paragraph.
    private static func unfinishedRest(of text: [UInt8], past found: [ParsedDefinition]) -> ArraySlice<UInt8>? {
        // Each definition runs through its line ending, the last through the one reading it adds.
        let rest = text[min(found.reduce(0) { $0 + $1.source.count }, text.count)...]
        guard rest.contains(where: isNotWhitespace), found.isEmpty || startsAsDefinition(rest) else {
            return nil
        }
        return rest
    }

    /// Whether `rest` starts as a definition half typed: a label still open at its first line's end (a label can run on
    /// past it), or closed by `]` with `:` right after it or nothing more on the line. (A footnote's, finished, reads as
    /// a block of its own, which the save check finds, reading the file again.)
    private static func startsAsDefinition(_ rest: ArraySlice<UInt8>) -> Bool {
        guard rest.first == UInt8(ascii: "[") else {
            return false
        }
        // An escaped `]` (`\]`) reads as `]` in the paragraph, which no longer shows its text as written, so the file is
        // read again whatever this says: the first `]` will do.
        let isLineEnd = { (byte: UInt8) in byte == 10 || byte == 13 }
        let line = rest.prefix { !isLineEnd($0) }
        guard let close = line.firstIndex(of: UInt8(ascii: "]")) else {
            return true
        }
        let after = line[(close + 1)...]
        return after.first == UInt8(ascii: ":") || after.allSatisfy { $0 == 32 || $0 == 9 }
    }

    static func isNotWhitespace(_ byte: UInt8) -> Bool {
        byte != 32 && byte != 9 && byte != 10 && byte != 13
    }

    /// The sort of definition an edited footnote or reference definition leaf holding `content` is now, as parsing
    /// would read it, or `nil` when it reads as neither (`paragraphText(ofUnreadDefinition:content:)`).
    static func definitionReason(of content: LeafContent) -> RawReason? {
        let text = definitionText(of: content.asText)
        if BlockWalker.startsFootnoteDefinition(text) {
            return .footnoteDefinition
        }
        return CMarkReferences.leadingDefinitions(in: text[...]).isEmpty ? nil : .referenceDefinition
    }

    /// A definition leaf's text as a paragraph's content: past its containers' prefixes and each line's indentation.
    private func definitionText(of leaf: Leaf) -> [UInt8] {
        switch leaf.body {
        case .source(let range):
            ContentExtractor(source: source).extract(kind: .paragraph, containers: leaf.containers, range: range).text
        case let .moved(range, prefixedFor):
            ContentExtractor(source: source).extract(kind: .paragraph, containers: prefixedFor, range: range).text
        case .edited(let edited):
            Self.definitionText(of: edited.content.asText)
        }
    }

    /// A definition leaf's raw text (edited, or read past its containers' prefixes) as cmark reads it as a paragraph's
    /// content: without each line's indentation.
    static func definitionText(of text: String) -> [UInt8] {
        let lines = Array(text.utf8).split(separator: 10, omittingEmptySubsequences: false)
        return Array(lines.map { $0.drop { $0 == 32 || $0 == 9 } }.joined(separator: [10]))
    }

    /// Whether `leaf` may read differently once the definitions of `labels` change (`ReferenceTable.labels(changedFrom:)`):
    /// an untouched one names one of them in brackets, or an edited one links through one. `words`, when given, are
    /// `labels`' (`LabelWords`), which an untouched ASCII leaf must hold to name one.
    func names(_ labels: Set<String>, in leaf: Leaf, words: LabelWords?) -> Bool {
        switch leaf.kind {
        case .paragraph, .heading, .tableRow:
            break
        default:
            return false
        }
        switch leaf.body {
        case .source(let range), .moved(let range, _):
            // Only a bracket can name a label; most leaves have none to read.
            let mayName = source.bytes.withUnsafeBufferPointer { all in
                let bytes = UnsafeBufferPointer(rebasing: all[range])
                let scan = ByteScan(bytes)
                return scan.holdsBracket && (!scan.isPlainASCII || words?.mayBeNamed(in: bytes) ?? true)
            }
            guard mayName, let text = LeafContentReader.extractedText(of: leaf, in: self) else {
                return false
            }
            return InlineParser.namesLabel(in: Array(text.utf8), where: labels.contains)
        case .edited(let edited):
            return edited.content.linksThrough(labels)
        }
    }

    /// `leaf` brought up to date with definitions that changed for `labels`, or `nil` when they change nothing it holds.
    /// `shown` holds those of `labels` defined on one side only, the ones an untouched leaf's measures follow.
    private func relinked(_ leaf: Leaf, changing labels: Set<String>, shown: Set<String>, words: LabelWords?) -> Leaf? {
        let untouched = !leaf.isEdited
        guard names(untouched ? shown : labels, in: leaf, words: untouched ? words : nil) else {
            return nil
        }
        var leaf = leaf
        switch leaf.body {
        case .source, .moved:
            let summary = Self.summary(of: LeafContentReader.content(of: leaf, in: self))
            guard summary != leaf.summary else {
                return nil
            }
            leaf.summary = summary
        case .edited(let edited):
            let content = edited.content.relinking(labels, through: references)
            guard content != edited.content else {
                return nil
            }
            leaf.body = .edited(EditedBody(
                content: content,
                prefixes: edited.prefixes,
                hiddenCells: edited.hiddenCells,
                writtenIn: edited.writtenIn,
                writtenAt: edited.writtenAt
            ))
        }
        return leaf
    }
}

extension ReferenceTable {
    /// The (normalized) labels this table defines otherwise than `old`, or that only one of them defines: links' alone.
    /// A note's change is left out, or a link whose label normalizes to the note's key (`[ ^x]: /u`) would relink and
    /// re-show what links through it; `footnotes(changedFrom:)` gives the notes'.
    func labels(changedFrom old: ReferenceTable) -> Set<String> {
        guard sources != old.sources else {
            return []
        }
        var changed = Set(sources.keys.filter { old.sources[$0] != sources[$0] })
        changed.formUnion(old.sources.keys.filter { sources[$0] == nil })
        return changed
    }
}

private extension LeafContent {
    func linksThrough(_ labels: Set<String>) -> Bool {
        switch self {
        case .inline(let inline):
            inline.linksThrough(labels)
        case .cells(let cells):
            cells.contains { $0.linksThrough(labels) }
        default:
            false
        }
    }

    /// This content with its reference links and images to `labels` following their definitions in `references`. One
    /// whose definition went keeps its destination and label: saving writes it inline while the label is undefined
    /// (`InlineSerializer.linkForm`), so it reads back as the same link, and as a reference again once it's defined.
    func relinking(_ labels: Set<String>, through references: ReferenceTable) -> LeafContent {
        switch self {
        case .inline(let inline):
            .inline(inline.relinking(labels, through: references))
        case .cells(let cells):
            .cells(cells.map { $0.relinking(labels, through: references) })
        default:
            self
        }
    }
}

private extension InlineContent {
    func linksThrough(_ labels: Set<String>) -> Bool {
        spans.contains { span in
            label(of: span).map { labels.contains(ReferenceTable.normalize($0)) } ?? false
        }
    }

    func relinking(_ labels: Set<String>, through references: ReferenceTable) -> InlineContent {
        var content = self
        for (index, span) in spans.enumerated() {
            guard let label = label(of: span), labels.contains(ReferenceTable.normalize(label)) else {
                continue
            }
            let definition = references.definition(for: label)
            switch span.style {
            case .link(var link):
                guard let definition else {
                    continue
                }
                link.destination = definition.destination
                link.title = definition.title
                content.spans[index].style = .link(link)
            case .image(var image):
                guard let definition else {
                    continue
                }
                image.source = definition.destination
                image.title = definition.title
                content.spans[index].style = .image(image)
            default:
                break
            }
        }
        return content
    }
}

extension InlineContent {
    /// The label a reference link or image at `span` resolves through. An image records none, so it's read from the
    /// source it keeps (`![alt][label]`, `![alt][]`, `![alt]`); one inside another run keeps only that run's, and is
    /// left as it shows.
    func label(of span: InlineSpan) -> String? {
        switch span.style {
        case .link(let link):
            if case .reference(let label) = link.form {
                return label
            }
            return nil
        case .image:
            // At the paragraph's end, the source keeps the blanks the parser trimmed.
            let source = origins.first { $0.displayRange == span.range }?.source.trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            guard let source, source.utf8.starts(with: "![".utf8), source.range(of: "](", options: .literal) == nil else {
                return nil
            }
            return InlineBuilder.referenceLabel(in: String(source.dropFirst()))
        default:
            return nil
        }
    }
}

/// What `MarkdownDocument.definitionsChanged(readingLinks:readingFootnotes:)` reads off the leaves.
private struct DefinitionLeaves {
    var table = ReferenceTable()
    var unfinished: [Int] = []
}
