import Foundation

/// How a leaf's body is written: copied, or as lines under new prefixes.
enum Body {
    case verbatim(Range<Int>)
    /// The leaf as `kind` (which can differ from the model's, as when indented code is written fenced), its lines
    /// without container prefixes, and whether verification compares its content: text generated from content, or
    /// moved code, HTML, and raw blocks, whose bytes are their content. A divider's lines are left empty, to be picked
    /// once what comes before it is written.
    case lines(LeafKind, [Line], comparesContent: Bool)
}

extension Writer {
    /// How `leaf` is written: verbatim when its bytes still fit where it sits, otherwise as lines.
    mutating func body(of leaf: Leaf, containers: ContainerPath, opening: Int) -> Body {
        let closesItem = previousText.map { previous in
            previous.containers.frames.dropFirst(ContainerPrefixes.sharedDepth(previous.containers, containers)).contains(where: Self.isItem)
        } ?? false
        let opensItem = containers.frames.dropFirst(opening).contains(where: Self.isItem)
        // A box the leaf's text starts with would read as the checkbox of the item opening on its line (not in a quote,
        // where cmark-gfm reads no box).
        let boxOpensItem = opensItem && !Self.isQuoted(containers) && Self.boxFollowsMarker(leaf.kind, opening: containers.frames.dropFirst(opening))
        var lines: [Line]
        switch leaf.body {
        case .source(let range) where containers === leaf.containers:
            return .verbatim(range)
        case .source(let range):
            let keepingTabs = Self.isTopLevel(leaf.containers, containers)
            let keepingPrefixes = leaf.containers == containers
            lines = movedLines(range, kind: leaf.kind, prefixedFor: leaf.containers, keepingTabs: keepingTabs, keepingPrefixes: keepingPrefixes)
        case let .moved(range, prefixedFor):
            let keepingTabs = Self.isTopLevel(prefixedFor, containers)
            lines = movedLines(range, kind: leaf.kind, prefixedFor: prefixedFor, keepingTabs: keepingTabs, keepingPrefixes: prefixedFor == containers)
        case .edited:
            return regenerated(leaf, containers: containers, opensItem: opensItem, closesItem: closesItem, escapesBox: boxOpensItem)
        }
        if closesItem, !opensItem {
            droppingContinuingIndent(&lines, containers: containers)
        }
        let isIndented = lines.first.map { $0.text.first == 32 || $0.text.first == 9 } ?? false
        switch leaf.kind {
        case .thematicBreak where opensItem || (lines.first?.text.drop { $0 == 32 || $0 == 9 }.first == UInt8(ascii: "-") && !followsBlankLine):
            // Its own rule would read as something else here (`Writer.thematicBreak`).
            return .lines(.thematicBreak, [], comparesContent: false)
        case .code where closesItem && isIndented, .code(.indented) where opensItem:
            // Code's indent is its own; a list ending right above would claim it, and one starting on its line
            // would count it toward the item's.
            return regenerated(leaf, containers: containers, opensItem: opensItem, closesItem: closesItem, escapesBox: boxOpensItem)
        case _ where boxOpensItem && Self.startsWithBox(lines.first.map { String(utf8: $0.text) } ?? ""):
            // A paragraph or setext heading that now opens an item, starting with `[ ]` or `[x]`, would read as the item's
            // checkbox.
            return regenerated(leaf, containers: containers, opensItem: opensItem, closesItem: closesItem, escapesBox: boxOpensItem)
        default:
            break
        }
        var isText: Bool
        switch leaf.kind {
        case .code, .htmlBlock, .raw, .frontMatter:
            isText = true
        default:
            isText = false
        }
        // A list now ending right above takes in a first line that starts indented, as more of its last item. (Code was
        // regenerated above; an HTML or raw block's few leading spaces don't change it, so its trimmed text isn't
        // compared with the indented original.)
        if closesItem, isIndented, let first = lines.first?.text {
            lines[0].text = Array(first.drop { $0 == 32 || $0 == 9 })
            isText = false
        }
        return .lines(leaf.kind, lines, comparesContent: isText)
    }

    /// Writes lines under `containers`' prefixes, the first after the markers of the frames from `opening` on.
    mutating func emit(_ lines: [Line], containers: ContainerPath, opening: Int) {
        for (index, line) in lines.enumerated() {
            if index == 0 {
                var fresh = ContainerPrefixes.firstLine(containers, opening: opening, blank: line.text.isEmpty)
                if line.text.isEmpty, !blankMarkerFits(fresh, containers: containers) {
                    fresh = ContainerPrefixes.firstLine(containers, opening: opening)
                }
                let prefixed = Self.kept(line.prefix, over: fresh) + line.text
                output += line.text.isEmpty ? Self.trimmingSpaces(prefixed) : prefixed
            } else if line.isLazy {
                output += (line.prefix ?? []) + line.text
            } else if line.text.isEmpty {
                output += ContainerPrefixes.blankLine(containers, depth: containers.depth)
            } else {
                output += Self.kept(line.prefix, over: ContainerPrefixes.continuation(containers)) + line.text
            }
            output += line.ending
        }
    }

    /// `lines`, for a leaf in `containers` that opens no item, without a kept first-line prefix whose indent reaches the
    /// content column of the outermost item closing right above (`previousText`'s): written there, the leaf would read
    /// as more of that item. A smaller indent stays, as it read.
    private func droppingContinuingIndent(_ lines: inout [Line], containers: ContainerPath) {
        guard let prefix = lines.first?.prefix, let (column, quotes) = closingItemColumn(above: containers) else {
            return
        }
        if ContainerPrefixes.columns(Self.indent(prefix, quotes: quotes)) >= column {
            lines[0].prefix = nil
        }
    }

    /// Whether an empty item's marker, moved right (`ContainerPrefixes.firstLine(blank:)`) to the columns in `prefix`,
    /// stays short of the content column of the item closing above: there it would read as more of that item (a
    /// setext underline under its text, or a nested item).
    private func blankMarkerFits(_ prefix: [UInt8], containers: ContainerPath) -> Bool {
        guard case .listItem(let item)? = containers.frames.last, let (column, _) = closingItemColumn(above: containers) else {
            return true
        }
        return ContainerPrefixes.columns(prefix) - ContainerPrefixes.width(of: item.marker) < column
    }

    /// The content column of the outermost item that closes between `previousText` and a leaf in `containers`, which
    /// a line indented that far continues, and how many quotes the two share. `nil` when no item closes, or a quote
    /// closes first and takes the items inside it along: no line without its `>` continues them.
    private func closingItemColumn(above containers: ContainerPath) -> (column: Int, sharedQuotes: Int)? {
        guard let previousText else {
            return nil
        }
        let frames = previousText.containers.frames
        let shared = ContainerPrefixes.sharedDepth(previousText.containers, containers)
        guard let item = frames.indices.dropFirst(shared).first(where: { Self.isItem(frames[$0]) }),
              !frames[shared..<item].contains(where: { !Self.isItem($0) }) else {
            return nil
        }
        let column = ContainerPrefixes.columns(ContainerPrefixes.continuation(ContainerPath(Array(frames.prefix(item + 1)))))
        return (column, frames.prefix(shared).count { !Self.isItem($0) })
    }

    /// The start of `prefix` before the leaf's own markers: the first `quotes` `>`s (the quotes it shares with what
    /// closes above) and whitespace, which is what places it against those items' content.
    private static func indent(_ prefix: [UInt8], quotes: Int) -> [UInt8] {
        var seen = 0
        var end = 0
        while end < prefix.count {
            if prefix[end] == UInt8(ascii: ">") {
                guard seen < quotes else {
                    break
                }
                seen += 1
            } else if prefix[end] != 32, prefix[end] != 9 {
                break
            }
            end += 1
        }
        return Array(prefix[..<end])
    }

    /// `original`, a line's prefix as it was written, where it writes the markers `fresh` does, whitespace aside: a tab
    /// or four spaces nesting an item, or `>` without its space, stay as written; a renumbered item, a checkbox, or a
    /// marker that moved takes the prefix written afresh.
    static func kept(_ original: [UInt8]?, over fresh: [UInt8]) -> [UInt8] {
        guard let original else {
            return fresh
        }
        // A checked box is `[x]` written afresh, and `[X]` as some write it.
        let markers = { (bytes: [UInt8]) in bytes.filter { $0 != 32 && $0 != 9 }.map { $0 == UInt8(ascii: "X") ? UInt8(ascii: "x") : $0 } }
        return markers(original) == markers(fresh) ? original : fresh
    }

    /// A divider, written as `---` only where nothing else can read it: after a blank line (directly under text, it
    /// underlines a setext heading) and not first in the file (where `---` opens front matter). A list marker on the
    /// same line takes `___` (`- ---` and `* ***` are dividers themselves); anywhere else, `***`.
    func thematicBreak(containers: ContainerPath, opening: Int) -> String {
        if containers.frames.dropFirst(opening).contains(where: Self.isItem) {
            return "___"
        }
        return followsBlankLine ? "---" : "***"
    }

    // MARK: Lines

    /// Whether a leaf written for `old` containers is written into `new` ones with no prefixes either way, which leaves
    /// every column where it was.
    private static func isTopLevel(_ old: ContainerPath, _ new: ContainerPath) -> Bool {
        old.frames.isEmpty && new.frames.isEmpty
    }

    /// Source lines with the prefixes they were written for removed: what follows each line's container markers.
    ///
    /// Tabs in the columns the leaf's own syntax takes (a code block's indent, a paragraph's leading space) become
    /// spaces: a tab's width depends on the column it starts at, which new prefixes change, so kept as a tab it could
    /// take more or fewer of them. Every tab past those columns is content (Go code, a Makefile recipe) and stays. With
    /// no prefixes before or after (`keepingTabs`), no column moves, and the tabs stay as written. A paragraph's or
    /// heading's lines in the containers they were written for (`keepingPrefixes`) also carry the prefixes they had,
    /// indentation and all, which writing keeps where the markers are the same (`emit`).
    private func movedLines(
        _ range: Range<Int>,
        kind: LeafKind,
        prefixedFor containers: ContainerPath,
        keepingTabs: Bool,
        keepingPrefixes: Bool
    ) -> [Line] {
        let source = document.source
        let extractor = ContentExtractor(source: source)
        var lines: [Line] = []
        var syntaxColumns: Int?
        var line = source.line(containing: range.lowerBound)
        while line < source.lineCount, source.lineStarts[line] < range.upperBound {
            let lineRange = source.lineRange(line)
            let cursor = extractor.stripContainers(lineRange, containers: containers, isFirstLine: lines.isEmpty)
            let rest = cursor.rest
            // A fence's body loses as many columns of indent as the fence had.
            let limit = syntaxColumns ?? Self.syntaxColumns(of: kind, fenceIndent: min(cursor.indent, 3))
            syntaxColumns = limit
            var column = cursor.column + rest.padding
            var expanded = rest.padding
            var text = Array(repeating: UInt8(ascii: " "), count: rest.padding)
            var index = rest.range.lowerBound
            while !keepingTabs, index < rest.range.upperBound, expanded < limit, source.bytes[index] == 32 || source.bytes[index] == 9 {
                let width = source.bytes[index] == 9 ? 4 - column % 4 : 1
                text += repeatElement(UInt8(ascii: " "), count: width)
                column += width
                expanded += width
                index += 1
            }
            var written = Line(
                text: text + source.bytes[index..<rest.range.upperBound],
                ending: Array(source.bytes[rest.range.upperBound..<lineRange.upperBound]),
                isLazy: cursor.isLazy && !lines.isEmpty
            )
            if keepingPrefixes, kind.takesInlineText, rest.padding == 0 {
                var start = rest.range.lowerBound
                while start < rest.range.upperBound, source.bytes[start] == 32 || source.bytes[start] == 9 {
                    start += 1
                }
                written.prefix = Array(source.bytes[lineRange.lowerBound..<start])
                written.text = Array(source.bytes[start..<rest.range.upperBound])
            }
            lines.append(written)
            line += 1
        }
        return lines
    }

    /// The leaf rendered from its content, re-parsed to check it reads back, and rendered in safe mode when it
    /// doesn't. Indented code that opens a list item or follows one is written fenced, as is indented code starting or
    /// ending with a blank line (a Return at its end): its indent would otherwise count toward the item's, and the file
    /// reads a blank line around indented code as the gap beside it.
    private mutating func regenerated(_ leaf: Leaf, containers: ContainerPath, opensItem: Bool, closesItem: Bool, escapesBox: Bool) -> Body {
        guard leaf.kind != .thematicBreak else {
            return .lines(.thematicBreak, [], comparesContent: false)
        }
        let content = LeafContentReader.content(of: leaf, in: document)
        var kind = leaf.kind
        if kind == .code(.indented), opensItem || closesItem || Self.hasBlankEdge(content) {
            kind = .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: ""))
        }
        // Written with the runs' sources; failing that (a run's kept bytes can meet new text and read as syntax there: `a <`
        // and `b >` around a deleted space make a tag), with the literal punctuation where plain runs meet others written
        // afresh; then without the runs that meet new text, the ones past them keeping theirs; then all afresh from the
        // text; and last, in safe mode.
        var attempts = [(content, false)]
        // Which runs meet new text is told from punctuation trimmed only where runs meet each other: trimmed at the
        // block's ends too, a run there would seem to meet some.
        let besideNewText = Self.withoutOriginsBesideNewText(Self.trimmingPunctuation(content, atBlockEnds: false) ?? content)
        let fallbacks = [Self.trimmingPunctuation(content, atBlockEnds: true), besideNewText, Self.withoutOrigins(content)]
        attempts += fallbacks.compactMap { $0.map { ($0, false) } }
        attempts.append((content, true))
        var lines: [String] = []
        for (index, attempt) in attempts.enumerated() {
            lines = Self.escapingBox(LeafRenderer.lines(kind: kind, content: attempt.0, safe: attempt.1), escaping: escapesBox)
            if ReparseVerifier.readsBack(lines, as: kind, content: content, references: document.references) {
                break
            }
            if index == attempts.count - 1 {
                unverified.insert(leaf.id)
            }
        }
        if case .edited(let edited) = leaf.body, !edited.hiddenCells.isEmpty, case .tableRow = kind, let row = lines.first,
           row.hasSuffix(" |") {
            // Read back, they're past the columns again.
            lines[0] = String(row.dropLast(2)) + edited.hiddenCells.map { " | " + $0 }.joined() + " |"
        }
        if closesItem, !Self.isCode(kind), let first = lines.first {
            lines[0] = String(first.drop { $0 == " " || $0 == "\t" })
        }
        // An edited paragraph's lines keep the prefixes it was written with while its containers are written as they were
        // (renumbering a list can widen its markers, and the indentation its items need).
        var prefixes: LinePrefixes?
        if case .edited(let edited) = leaf.body, edited.prefixes?.containers == containers {
            prefixes = edited.prefixes
        }
        // A setext heading's underline takes the prefix written afresh: one kept from an indented line of its text would
        // indent it out of being an underline.
        let underline = if case .heading(_, .setext) = kind { lines.count - 1 } else { lines.count }
        var written = lines.enumerated().map { index, text in
            Line(text: Array(text.utf8), ending: lineEnding, prefix: index == 0 ? prefixes?.first : index < underline ? prefixes?.continuation : nil)
        }
        if closesItem, !opensItem {
            droppingContinuingIndent(&written, containers: containers)
        }
        return .lines(kind, written, comparesContent: true)
    }

    /// `content` with its plain runs' literal punctuation at their edges written afresh: punctuation kept beside an edit
    /// (or, `atBlockEnds`, that Return or a deletion left at the block's start or end) can read as syntax with what's now
    /// next to it. `nil` when that changes nothing.
    private static func trimmingPunctuation(_ content: LeafContent, atBlockEnds: Bool) -> LeafContent? {
        func trimmed(_ inline: InlineContent) -> InlineContent {
            let units = Array(inline.text.utf16)
            let origins = inline.origins.compactMap { origin -> InlineOrigin? in
                guard !inline.spans.contains(where: { $0.range.overlaps(origin.displayRange) }) else {
                    return origin
                }
                let shown = String(decoding: units[origin.displayRange], as: UTF16.self)
                let start = atBlockEnds || origin.displayRange.lowerBound > 0
                let end = atBlockEnds || origin.displayRange.upperBound < units.count
                return origin.trimmingPunctuation(shown: shown, start: start, end: end)
            }
            return InlineContent(text: inline.text, spans: inline.spans, origins: origins)
        }
        switch content {
        case .inline(let inline):
            let kept = trimmed(inline)
            return kept.origins == inline.origins ? nil : .inline(kept)
        case .cells(let cells):
            let kept = cells.map(trimmed)
            return kept.map(\.origins) == cells.map(\.origins) ? nil : .cells(kept)
        default:
            return nil
        }
    }

    /// `content` without the runs' sources that meet text written afresh (an edit's kept ends, and runs typed beside),
    /// whose bytes the new text can turn into syntax; runs further off keep theirs. `nil` when that leaves out none, or all.
    private static func withoutOriginsBesideNewText(_ content: LeafContent) -> LeafContent? {
        func apart(_ inline: InlineContent) -> InlineContent {
            let origins = inline.origins.sorted { $0.displayRange.lowerBound < $1.displayRange.lowerBound }
            let kept = origins.indices.filter { index in
                let before = index == 0 ? 0 : origins[index - 1].displayRange.upperBound
                let after = index == origins.count - 1 ? inline.length : origins[index + 1].displayRange.lowerBound
                return origins[index].displayRange.lowerBound == before && origins[index].displayRange.upperBound == after
            }.map { origins[$0] }
            return InlineContent(text: inline.text, spans: inline.spans, origins: kept)
        }
        let isPartial: (InlineContent, InlineContent) -> Bool = { old, new in
            !new.origins.isEmpty && new.origins.count < old.origins.count
        }
        switch content {
        case .inline(let inline):
            let kept = apart(inline)
            return isPartial(inline, kept) ? .inline(kept) : nil
        case .cells(let cells):
            let kept = cells.map(apart)
            return zip(cells, kept).contains(where: isPartial) ? .cells(kept) : nil
        default:
            return nil
        }
    }

    /// `content` without the runs' sources, to write all of it from its text; `nil` when it has none to leave out.
    private static func withoutOrigins(_ content: LeafContent) -> LeafContent? {
        switch content {
        case .inline(let inline) where !inline.origins.isEmpty:
            .inline(InlineContent(text: inline.text, spans: inline.spans))
        case .cells(let cells) where cells.contains(where: { !$0.origins.isEmpty }):
            .cells(cells.map { InlineContent(text: $0.text, spans: $0.spans) })
        default:
            nil
        }
    }

    /// Whether `line` starts (past its indent) with `[ ]`, `[x]`, or `[X]` and then a space or tab: as a list item's first
    /// text, the item's checkbox. (cmark-gfm wants the space, and reads no checkbox in a quote.)
    private static func startsWithBox(_ line: String) -> Bool {
        let text = line.drop { $0 == " " || $0 == "\t" }
        let after = text.dropFirst(3).first
        return ["[ ]", "[x]", "[X]"].contains(text.prefix(3)) && (after == " " || after == "\t")
    }

    /// Whether a box a leaf of `kind` starts with would follow the marker of an item opening on its line (`frames`, the
    /// frames that open there): a paragraph's would, and a setext heading's unless the item is a task, whose marker and
    /// box go on a line of their own before a heading (`ownLineTaskBox`).
    private static func boxFollowsMarker(_ kind: LeafKind, opening frames: ArraySlice<ContainerFrame>) -> Bool {
        switch kind {
        case .paragraph:
            return true
        case .heading(_, .setext):
            for case .listItem(let item) in frames.reversed() {
                return item.task == nil
            }
            return false
        default:
            return false
        }
    }

    private static func isQuoted(_ containers: ContainerPath) -> Bool {
        containers.frames.contains { frame in
            if case .quote = frame {
                return true
            }
            return false
        }
    }

    /// A leaf's lines with a checkbox its first line starts with escaped, when `escaping` (`boxFollowsMarker`): `[ ]` as
    /// `\[ ]`, and `[x]` as `[x\]` (cmark-gfm, unlike Markneat, checks a task whose first line holds `[x]` anywhere).
    private static func escapingBox(_ lines: [String], escaping: Bool) -> [String] {
        guard escaping, let first = lines.first, startsWithBox(first) else {
            return lines
        }
        let indent = first.prefix { $0 == " " || $0 == "\t" }
        let text = first.dropFirst(indent.count)
        var lines = lines
        lines[0] = text.hasPrefix("[ ]") ? indent + "\\" + text : indent + text.prefix(2) + "\\" + text.dropFirst(2)
        return lines
    }

    // MARK: Checks

    /// How many leading columns a leaf's own syntax takes from each line: an indented code block's 4, a fenced one's
    /// fence indent, all of a paragraph's (CommonMark drops them), and none of an HTML, raw, or front matter block's.
    private static func syntaxColumns(of kind: LeafKind, fenceIndent: Int) -> Int {
        switch kind {
        case .code(.indented):
            4
        case .code(.fenced):
            fenceIndent
        case .htmlBlock, .raw, .frontMatter:
            0
        default:
            .max
        }
    }

    private static func isCode(_ kind: LeafKind) -> Bool {
        if case .code = kind {
            return true
        }
        return false
    }

    /// Whether text's first or last line holds nothing but spaces and tabs (empty text included).
    private static func hasBlankEdge(_ content: LeafContent) -> Bool {
        guard case .text(let text) = content else {
            return false
        }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: InlineSerializer.isLineEnding)
        return [lines.first, lines.last].contains { line in line?.allSatisfy { $0 == " " || $0 == "\t" } ?? true }
    }

    static func isItem(_ frame: ContainerFrame) -> Bool {
        if case .listItem = frame {
            return true
        }
        return false
    }
}

private extension LeafKind {
    /// A paragraph or heading: inline text after its line prefixes, whose leading spaces a parse drops.
    var takesInlineText: Bool {
        switch self {
        case .paragraph, .heading:
            true
        default:
            false
        }
    }
}
