import Foundation

/// A document written out, and the same document re-based on what was written.
public struct SerializedDocument: Sendable {
    public let bytes: [UInt8]
    /// Every leaf clean again, pointing into `bytes`, with its identity kept.
    public let document: MarkdownDocument
    /// Leaves whose Markdown didn't read back as what the model holds (their content, or the blocks and containers
    /// around them), even in safe mode; written anyway, as the closest rendering available.
    public let unverified: [BlockID]
    /// Whether `document` is the written file parsed again, because it read back differently than the model: its
    /// blocks may not be the model's blocks, so a view showing those must reload.
    public let isReparsed: Bool
}

/// Writes a `MarkdownDocument` back to Markdown.
///
/// Clean leaves are copied byte for byte, so a save only changes what was edited. Edited leaves are rendered from
/// their content, moved leaves get new container prefixes in front of their original text, and leaves added by an edit
/// get a separator from `TriviaPolicy`. Every changed leaf is then checked in context: the whole top-level blocks
/// around it are parsed again and compared with the model (`ReparseVerifier`).
public enum MarkdownSerializer {
    /// An image as Markdown, as an edited block writes it: its HTML tag as written, or `![alt](destination "title")`
    /// escaped to read back.
    public static func markdown(of image: ImageSpec) -> String {
        InlineSerializer.image(image, safe: false)
    }

    /// Writes `document`. `verifyingContext` re-parses around every changed leaf to catch Markdown that reads back
    /// differently; text bound for the clipboard rather than a file skips it.
    public static func serialize(_ document: MarkdownDocument, verifyingContext: Bool = true) -> SerializedDocument {
        var writer = Writer(document: document, verifiesContext: verifyingContext)
        for leaf in document.leaves {
            writer.write(leaf)
        }
        return writer.finish()
    }
}

struct Writer {
    let document: MarkdownDocument
    let lineEnding: [UInt8]
    var output: [UInt8] = []
    var leaves: [Leaf] = []
    /// Whether each written leaf was written other than byte for byte, which `ReparseVerifier` checks in context.
    var rewritten: [Bool] = []
    /// Whether the check also compares each written leaf's content (`Body.lines`).
    var comparesContent: [Bool] = []
    let verifiesContext: Bool
    var unverified: Set<BlockID> = []
    /// Indices in `leaves` of reference definitions, read once everything is written.
    var definitionLeaves: [Int] = []
    var numbering: ListNumbering
    /// The last leaf written, with the kind and containers it was written with.
    var previous: Leaf?
    /// The last leaf written that wrote more than blank lines: the items open on its last line stay open for what comes
    /// next, through any blank lines (empty paragraphs) after it.
    var previousText: Leaf?
    /// Whether `previousText` (unless it's an empty item's marker), or a blank line since, was written other than byte
    /// for byte: an item that had no text may have some now, or have lost the text after it that closed it, and the
    /// leaf after, written as it was, would read as more of it.
    var previousTextChanged = false
    /// The frame index of the list item the last leaf written opened with its marker alone (`-`, or `- [ ] `), which
    /// reads as an item starting with a blank line: another blank line ends it, so none goes before more of it.
    var blankItemOpened: Int?

    init(document: MarkdownDocument, verifiesContext: Bool) {
        self.document = document
        self.verifiesContext = verifiesContext
        lineEnding = Array(document.source.lineEnding.rawValue.utf8)
        numbering = ListNumbering(document)
        output.reserveCapacity(document.source.bytes.count + 1024)
        leaves.reserveCapacity(document.leaves.count)
    }

    mutating func write(_ leaf: Leaf) {
        var containers = numbering.path(for: leaf.containers)
        // Whatever comes next starts on a line of its own, even after a last line that had no line ending.
        if !output.isEmpty, output.last != 10, output.last != 13 {
            output += lineEnding
        }
        let triviaStart = output.count
        let shared = previous.map { ContainerPrefixes.sharedDepth($0.containers, containers) } ?? 0
        var opening = writeTrivia(leaf, containers: containers, shared: shared)
        let body = body(of: leaf, containers: containers, opening: opening)
        var kind = leaf.kind
        if case .lines(let writtenKind, let lines, _) = body {
            kind = writtenKind
            if needsBlankLineBefore(lines.first?.text ?? [], containers: containers, opening: opening) {
                output += ContainerPrefixes.blankLine(containers, depth: shared) + lineEnding
            }
            // A task box goes on the marker's line only right before a paragraph (cmark-gfm reads nothing else after
            // one, not even a nested list's marker). Anywhere else the marker and box get a line of their own, which
            // belongs to the separator, as a parse would read it.
            if let task = Self.ownLineTaskBox(kind: kind, containers: containers, opening: opening) {
                output += Self.trimmingSpaces(ContainerPrefixes.firstLine(ContainerPath(Array(containers.frames.prefix(task + 1))), opening: opening))
                output += lineEnding
                opening = task + 1
                containers = Self.opening(containers, onOwnLineAt: task)
            }
        }
        let bodyStart = output.count
        switch body {
        case .verbatim(let range):
            output += document.source.bytes[range]
        case .lines(_, var lines, _):
            if kind == .thematicBreak, lines.isEmpty {
                // Picked now, since it depends on what was just written before it.
                lines = [Line(text: Array(thematicBreak(containers: containers, opening: opening).utf8), ending: lineEnding)]
            }
            emit(lines, containers: containers, opening: opening)
        }
        record(leaf, as: kind, in: containers, trivia: triviaStart..<bodyStart, body: body)
    }

    /// Adds the leaf as written to the re-based document's leaves.
    private mutating func record(_ leaf: Leaf, as kind: LeafKind, in containers: ContainerPath, trivia: Range<Int>, body: Body) {
        var written = Leaf(
            id: leaf.id,
            kind: kind,
            containers: containers,
            trivia: .source(trivia),
            body: .source(trivia.upperBound..<output.count),
            summary: leaf.summary
        )
        if case .edited(let edited) = leaf.body {
            written.summary = MarkdownDocument.summary(of: edited.content)
        }
        if case .raw(.referenceDefinition) = leaf.kind {
            definitionLeaves.append(leaves.count)
        }
        switch body {
        case .verbatim:
            rewritten.append(false)
            comparesContent.append(false)
        case .lines(_, _, let compares):
            rewritten.append(true)
            comparesContent.append(compares)
        }
        // An empty paragraph in a quote writes the quote's `>` and nothing else: a blank line there, too, unless it opens
        // a container: an item, whose marker on the line before (in its separator) stays open for what comes next, or
        // the quote itself, an empty quote that closes the list before it.
        let isQuotedBlank = kind == .paragraph && containers.frames.dropFirst(
            ContainerPrefixes.sharedDepth(previous?.containers ?? .root, containers)
        ).isEmpty
        leaves.append(written)
        previous = written
        let bodyBytes = output[trivia.upperBound...]
        blankItemOpened = nil
        // What was written, as cmark-gfm reads it: a divider (`- * * *`) or a task's text (`- [ ] -`) can write markers
        // alone too, but past the column the item's text starts at, which a marker with nothing after it sets.
        if case .listItem(let item) = containers.frames.last, LineClassifier.isMarkerOnly(bodyBytes),
           Self.placesContent(of: item, at: bodyBytes, in: containers) {
            blankItemOpened = containers.depth - 1
        }
        if bodyBytes.contains(where: { $0 != 32 && $0 != 9 && $0 != 10 && $0 != 13 && !(isQuotedBlank && $0 == 62) }) {
            previousText = written
            previousTextChanged = rewritten.last == true && blankItemOpened == nil
        } else if rewritten.last == true {
            previousTextChanged = true
        }
    }

    /// Whether `line`, an empty item's marker written alone, puts the item's text where the item's later lines are
    /// written (its content indent): an item opened by its marker alone takes its text column from the marker, one
    /// space past it (a task's from the spaces before its box), whatever spaces followed the marker before it was
    /// emptied (`-   a`).
    private static func placesContent(of item: ListItemFrame, at line: ArraySlice<UInt8>, in containers: ContainerPath) -> Bool {
        var meter = LinePrefixMeter(line)
        guard meter.strip(containers.frames.dropLast()) else {
            return false
        }
        let start = meter.column
        guard meter.takeMarker() != nil else {
            return false
        }
        guard item.task != nil else {
            return meter.column - start + 1 == item.contentIndent && meter.isAtLineEnd
        }
        // A task's text starts at its box, past the spaces after the marker.
        meter.take(4)
        return meter.column - start == item.contentIndent && meter.takeBox() && meter.isAtLineEnd
    }

    /// The task item frame, at or after `opening`, whose marker and box need a line of their own before a leaf of
    /// `kind`: any but a paragraph (or an empty item) right inside it.
    private static func ownLineTaskBox(kind: LeafKind, containers: ContainerPath, opening: Int) -> Int? {
        guard let task = containers.frames.indices.dropFirst(opening).first(where: { index in
            if case .listItem(let item) = containers.frames[index] {
                return item.task != nil
            }
            return false
        }) else {
            return nil
        }
        return (kind == .paragraph || kind == .empty) && task == containers.depth - 1 ? nil : task
    }

    /// `containers` with the item at `index` marked as opening on a line of its own.
    private static func opening(_ containers: ContainerPath, onOwnLineAt index: Int) -> ContainerPath {
        var frames = containers.frames
        if case .listItem(var item) = frames[index] {
            item.opensOnOwnLine = true
            frames[index] = .listItem(item)
        }
        return ContainerPath(frames)
    }

    mutating func finish() -> SerializedDocument {
        let epilogueStart = output.count
        switch document.epilogue {
        case .automatic:
            if !output.isEmpty, output.last != 10, output.last != 13 {
                output += lineEnding
            }
        default:
            output += document.bytes(of: document.epilogue)
        }
        let source = SourceBuffer(bytes: output)
        var rebased = document.rebased(
            source: source,
            leaves: PersistentBTree(leaves),
            references: references(in: source),
            epilogue: .source(epilogueStart..<output.count)
        )
        var isReparsed = false
        // The file reads differently than the model said, or its link definitions changed (one joined onto the block
        // before, or edited), which changes links in blocks nobody touched: from here on, the model follows the file.
        // Their sources, which links resolve from, not their parsed titles: cmark keeps a title it scanned past a
        // definition's line and then rejected, which reading the definition alone doesn't, and every save would reparse.
        if verifiesContext, !verifyRewrittenLeaves(references: rebased.references) || rebased.references.sources != document.references.sources {
            rebased = rebased.reparsedKeepingIdentities(writtenLeaves: leaves)
            isReparsed = true
        }
        let ordered = leaves.map(\.id).filter(unverified.contains)
        return SerializedDocument(bytes: output, document: rebased, unverified: ordered, isReparsed: isReparsed)
    }

    // MARK: Trivia

    /// Writes the separator before `leaf` and returns the index of the first container frame that opens on the leaf's
    /// own first line. An item whose marker sits alone on the line before (`-`, then `  text`) opens in the separator.
    private mutating func writeTrivia(_ leaf: Leaf, containers: ContainerPath, shared: Int) -> Int {
        // More of an item opened by its marker alone, which a blank line would end (an item emptied, or one moved into).
        let followsBlankItem = blankItemOpened.map { shared > $0 } ?? false
        guard case .source(let range) = leaf.trivia else {
            writeNewTrivia(leaf, containers: containers, followsBlankItem: followsBlankItem)
            return shared
        }
        if case .source = leaf.body, containers === leaf.containers, !followsBlankItem {
            // Copied as it is, with the leaf after it; which frames open where doesn't matter to a verbatim body.
            output += document.source.bytes[range]
            return shared
        }
        var lines = Self.lines(of: document.source.bytes[range])
        if followsBlankItem {
            lines.removeAll(where: Self.isBlankLine)
        }
        var opening = shared
        if let marker = lines.last, LineClassifier.isMarkerOnly(marker.text[...]) {
            while opening < containers.depth, case .listItem(let item) = containers.frames[opening], item.opensOnOwnLine {
                opening += 1
            }
        }
        let prefixesChanged: Bool
        switch leaf.body {
        case .moved(_, let prefixedFor):
            prefixesChanged = prefixedFor != containers
        default:
            prefixesChanged = containers !== leaf.containers
        }
        // A blank line between leaves carries the markers of the quotes that stay open across it. Those were written
        // for the leaf's old neighbors, so where it moved or they changed, it takes the ones open now.
        let openQuotes = containers.frames.prefix(shared).count { frame in
            if case .quote = frame {
                return true
            }
            return false
        }
        for index in lines.indices {
            let text = lines[index].text
            if index == lines.count - 1, opening > shared, LineClassifier.isMarkerOnly(text[...]) {
                if prefixesChanged {
                    let itemLine = ContainerPrefixes.firstLine(ContainerPath(Array(containers.frames.prefix(opening))), opening: shared)
                    lines[index].text = Self.trimmingSpaces(itemLine)
                }
            } else if LineClassifier.isBlank(text[...])
                ? openQuotes > 0
                : LineClassifier.isContainerOnly(text[...]) && (prefixesChanged || text.count(where: { $0 == UInt8(ascii: ">") }) != openQuotes) {
                // A blank line with no `>` would end the quotes that stay open: one written before a block that wasn't
                // in them (a block moved in after it).
                lines[index].text = ContainerPrefixes.blankLine(containers, depth: shared)
            }
            output += lines[index].text + lines[index].ending
        }
        return opening
    }

    /// A separator's line that's blank: nothing on it, or quote markers alone (no list marker opening an item).
    private static func isBlankLine(_ line: Line) -> Bool {
        LineClassifier.isContainerOnly(line.text[...]) && !LineClassifier.isMarkerOnly(line.text[...])
    }

    /// Writes a separator that isn't one read from the source: `TriviaPolicy`'s, or nothing more of an item opened by
    /// its marker alone can have.
    private mutating func writeNewTrivia(_ leaf: Leaf, containers: ContainerPath, followsBlankItem: Bool) {
        guard case .automatic = leaf.trivia else {
            output += document.bytes(of: leaf.trivia)
            return
        }
        guard !followsBlankItem else {
            return
        }
        let before = previous.map { TriviaPolicy.Previous(leaf: $0, containers: $0.containers, runsToBlankLine: previousRunsToBlankLine) }
        output += TriviaPolicy.separator(after: before, before: leaf, containers: containers, lineEnding: lineEnding)
    }

    /// A line holding only list markers needs a blank line before it under a paragraph that's still open (one whose
    /// containers all continue): it would underline that paragraph into a heading, or continue it, since an empty
    /// item, or an ordered one not starting at 1, can't interrupt a paragraph.
    private func needsBlankLineBefore(_ firstLine: [UInt8], containers: ContainerPath, opening: Int) -> Bool {
        guard let previous, previous.kind.isParagraphText, blankItemOpened == nil,
              ContainerPrefixes.sharedDepth(previous.containers, containers) == previous.containers.depth,
              !followsBlankLine else {
            return false
        }
        return containers.frames.dropFirst(opening).contains { frame in
            guard case .listItem(let item) = frame else {
                return false
            }
            if case .ordered(_, let number, _) = item.marker, number != 1 {
                return true
            }
            return firstLine.allSatisfy { $0 == 32 || $0 == 9 }
        }
    }

    // MARK: Helpers

    /// Whether the previous leaf, written as an HTML block, runs on until a blank line rather than an end marker.
    private var previousRunsToBlankLine: Bool {
        guard let previous, previous.kind == .htmlBlock, case .source(let range) = previous.body else {
            return false
        }
        let firstLine = output[range].prefix { $0 != 10 && $0 != 13 }
        let line = Array(firstLine)
        let source = SourceBuffer(bytes: line)
        guard source.lineCount > 0 else {
            return true
        }
        let cursor = ContentExtractor(source: source).stripContainers(source.lineRange(0), containers: previous.containers, isFirstLine: true)
        return LineClassifier.htmlBlockEndMarker(line[cursor.rest.range]) == nil
    }

    /// Whether the line before the output's end is blank (holding at most quote markers).
    var followsBlankLine: Bool {
        var end = output.count
        if end > 0, output[end - 1] == 10 {
            end -= 1
        }
        if end > 0, output[end - 1] == 13 {
            end -= 1
        }
        guard end < output.count else {
            return false
        }
        var start = end
        while start > 0, output[start - 1] != 10, output[start - 1] != 13 {
            start -= 1
        }
        return output[start..<end].allSatisfy { $0 == 32 || $0 == 9 || $0 == UInt8(ascii: ">") }
    }

    /// Splits bytes into lines, each with its line ending.
    static func lines(of bytes: ArraySlice<UInt8>) -> [Line] {
        var lines: [Line] = []
        var start = bytes.startIndex
        var index = bytes.startIndex
        while index < bytes.endIndex {
            if bytes[index] == 10 || bytes[index] == 13 {
                let textEnd = index
                if bytes[index] == 13, index + 1 < bytes.endIndex, bytes[index + 1] == 10 {
                    index += 1
                }
                lines.append(Line(text: Array(bytes[start..<textEnd]), ending: Array(bytes[textEnd...index])))
                start = index + 1
            }
            index += 1
        }
        if start < bytes.endIndex {
            lines.append(Line(text: Array(bytes[start...]), ending: []))
        }
        return lines
    }

    /// Drops trailing spaces, except the one a task box needs (`- [ ] ` with nothing after is a task; `- [ ]` isn't).
    static func trimmingSpaces(_ line: [UInt8]) -> [UInt8] {
        var line = line
        while line.last == UInt8(ascii: " ") {
            line.removeLast()
        }
        if line.last == UInt8(ascii: "]"), line.count >= 3, line[line.count - 3] == UInt8(ascii: "[") {
            line.append(UInt8(ascii: " "))
        }
        return line
    }

    /// The reference definitions as written, which edits to definition leaves may have changed.
    private func references(in source: SourceBuffer) -> ReferenceTable {
        var references = ReferenceTable()
        let extractor = ContentExtractor(source: source)
        for index in definitionLeaves {
            guard case .source(let range) = leaves[index].body else {
                continue
            }
            let content = extractor.extract(kind: .paragraph, containers: leaves[index].containers, range: range).text
            references.add(CMarkReferences.leadingDefinitions(in: content[...]))
        }
        return references
    }
}

/// One line of output: its text without the line ending, and the ending.
struct Line {
    var text: [UInt8]
    var ending: [UInt8]
    /// A lazy continuation line, written without container prefixes as it was found.
    var isLazy = false
    /// The prefix the line was written with before, for its containers as they still are: kept where it writes the
    /// markers the prefix written afresh would (`Writer.emit`).
    var prefix: [UInt8]?
}

private extension LeafKind {
    /// A paragraph, or a setext heading (a paragraph with an underline): text a following line can continue.
    var isParagraphText: Bool {
        switch self {
        case .paragraph, .heading(_, .setext):
            true
        default:
            false
        }
    }
}
