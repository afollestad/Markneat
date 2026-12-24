import Foundation

extension Writer {
    /// Parses the written text around every leaf that wasn't copied byte for byte and compares it with the model,
    /// marking the leaves of any window that reads back differently `unverified`; returns whether all read back. A
    /// leaf's own text is checked as it's rendered; this catches what only shows in context: a separator that lets a
    /// block merge into its neighbor, a list that swallows the block after it, a marker that opens a different container.
    ///
    /// A window runs from the start of the top-level block (or list item) before a rewritten leaf's to the end of the
    /// one after it, where every container opens and a parse can begin cleanly. Windows merge up to `mergedWindowSize`
    /// leaves (or further, where one holds the other), and one over `narrowedWindowSize` is narrowed to the blocks
    /// around its edits inside their list items (`narrowed(_:groups:)`). Structure is compared for every leaf in a
    /// window; content only where it could have changed (`Body.lines`), since copied text can only change in structure.
    ///
    /// A very long paragraph's content, parsed for this, is kept for the next key typed in it, in `rebased`, the document
    /// this save gives.
    mutating func verifyRewrittenLeaves(in rebased: MarkdownDocument) -> Bool {
        let windows = windows()
        // Each window read on its own thread: renumbering a long list rewrites thousands of items.
        let results = WindowResults(count: windows.count)
        let writer = self
        DispatchQueue.concurrentPerform(iterations: windows.count) { index in
            results.store(writer.readsBack(windows[index], in: rebased), at: index)
        }
        var allReadBack = true
        for (window, readsBack) in zip(windows, results.all) where !readsBack {
            allReadBack = false
            unverified.formUnion(window.leaves.filter { rewritten[$0] }.map { leaves[$0].id })
        }
        return allReadBack
    }

    /// Whether `checked`'s text, parsed, reads back as its leaves, which `rebased` holds as written.
    private func readsBack(_ checked: VerificationWindow, in rebased: MarkdownDocument) -> Bool {
        let window = checked.leaves
        let references = rebased.references
        // Where `text` starts in the file; text read without the containers it's inside is nowhere in it.
        var fileStart: Int?
        let text: [UInt8]
        if let inside = checked.inside {
            text = inside.text
        } else {
            let start = windowStart(at: leaves[window.lowerBound])
            fileStart = start
            // The last window takes in what follows the last leaf, which could read as a block of its own.
            let end = window.upperBound == leaves.count - 1 ? output.count : leaves[window.upperBound].bodyRange.upperBound
            text = Array(output[start..<end])
        }
        // A leading blank line keeps a window starting with `---` from reading as front matter.
        let prefix: [UInt8] = window.lowerBound > 0 ? lineEnding : []
        let parsed = MarkdownParser.parse(SourceBuffer(bytes: prefix + text))
        var blocks = expectedBlocks(in: window, references: references)
        if let depth = checked.inside?.depth {
            // Read without the containers it's inside, as its text was.
            blocks = blocks.map { block in
                let containers = ContainerPath(Array(block.containers.frames.dropFirst(depth)))
                return BlockSignature.Block(kind: block.kind, containers: containers, content: block.content)
            }
        }
        let expected = BlockSignature.sequence(blocks)
        let parsedLeaves = Array(parsed.leaves)
        let actual = BlockSignature.sequence(
            parsedLeaves.map { BlockSignature.Block(kind: $0.kind, containers: $0.containers, content: nil) },
            parsed: true
        )
        guard expected.map(\.structure) == actual.map(\.structure) else {
            return false
        }
        for (offset, signature) in expected.enumerated() {
            guard let model = signature.content else {
                continue
            }
            let content = Self.content(of: parsedLeaves[offset], in: parsed, references: references)
            guard BlockSignature.describe(content, kind: parsedLeaves[offset].kind).readsBack(as: model) else {
                return false
            }
            if let fileStart {
                keep(content, of: parsedLeaves[offset], movedBy: fileStart - prefix.count, among: window, in: rebased)
            }
        }
        return true
    }

    /// Keeps `content`, `parsed`'s, for the leaf of `window` written where it was read, where that's long enough. (Blocks
    /// and leaves don't pair up by count: an empty paragraph is no block.)
    private func keep(_ content: LeafContent, of parsed: Leaf, movedBy delta: Int, among window: ClosedRange<Int>, in rebased: MarkdownDocument) {
        guard parsed.bodyRange.count >= rebased.parsedContent.minimumBytes else {
            return
        }
        let range = parsed.bodyRange.lowerBound + delta..<parsed.bodyRange.upperBound + delta
        guard let written = leaves[window].first(where: { $0.bodyRange == range && $0.kind == parsed.kind }),
              let read = rebased.keepableSource(of: written), read.range == range else {
            return
        }
        rebased.keep(content, summary: MarkdownDocument.summary(of: content), readFrom: read, kind: written.kind)
    }

    /// The blocks the model says window `window`'s leaves are, as `verifyRewrittenLeaves` compares them with the file,
    /// whose definitions are `references`.
    private func expectedBlocks(in window: ClosedRange<Int>, references: ReferenceTable) -> [BlockSignature.Block] {
        // Whether a definition an edit left reading as blocks ending in indented code came last but for blank blocks,
        // which don't end the code: the leaf after it, untouched, can run on into it (a lazy line kept indented), so its
        // content is compared too.
        var followsBrokenCode = false
        return window.flatMap { index -> [BlockSignature.Block] in
            var content: LeafContent?
            let isEmptyParagraph = leaves[index].kind == .paragraph && isBlank(leaves[index])
            if comparesContent[index] || followsBrokenCode {
                // As it was written (`regenerated`).
                content = settledContent[leaves[index].id] ?? LeafContentReader.content(of: document.leaves[index], in: document)
            } else if isEmptyParagraph {
                // An empty paragraph kept from an earlier save: its blank line (or bare marker) reads as nothing.
                content = .inline(.empty)
            }
            if !isEmptyParagraph {
                followsBrokenCode = false
            }
            // The paragraph the file reads a definition an edit left unfinished as, after the definitions it still
            // starts with, which read as a block of their own.
            let containers = leaves[index].containers
            if case .raw = leaves[index].kind {
                let definition = LeafContentReader.content(of: document.leaves[index], in: document)
                // A note an edit left opening none, whose blocks then read apart, reads as those.
                if let blocks = MarkdownDocument.blockKinds(ofDefinition: leaves[index].kind, content: definition, references: references) {
                    followsBrokenCode = blocks.last == .code(.indented)
                    return blocks.map { BlockSignature.Block(kind: $0, containers: containers, content: nil) }
                }
                var read = [BlockSignature.Block(kind: leaves[index].kind, containers: containers, content: content)]
                if let paragraph = MarkdownDocument.paragraphText(ofUnreadDefinition: leaves[index].kind, content: definition) {
                    let shown: LeafContent? = comparesContent[index] ? .inline(paragraph) : nil
                    read = [BlockSignature.Block(kind: .paragraph, containers: containers, content: shown)]
                    if MarkdownDocument.startsWithDefinitions(definition) {
                        read.insert(BlockSignature.Block(kind: leaves[index].kind, containers: containers, content: nil), at: 0)
                    }
                }
                return read
            }
            return [BlockSignature.Block(kind: leaves[index].kind, containers: containers, content: content)]
        }
    }

    /// Where a window starting at `leaf` begins: at the marker line of an item opening on its own line before it, or
    /// else its body. The separator's other lines stay out: some would reopen the quotes of the block before, and the
    /// body opens its own.
    func windowStart(at leaf: Leaf) -> Int {
        var start = leaf.triviaRange.lowerBound
        for line in Self.lines(of: output[leaf.triviaRange]) {
            if LineClassifier.isMarkerOnly(line.text[...]) {
                return start
            }
            start += line.text.count + line.ending.count
        }
        return leaf.bodyRange.lowerBound
    }

    /// Whether a written leaf's lines hold nothing past its containers' prefixes.
    func isBlank(_ leaf: Leaf) -> Bool {
        let range = leaf.bodyRange
        var end = range.upperBound
        while end > range.lowerBound, output[end - 1] == 10 || output[end - 1] == 13 {
            end -= 1
        }
        guard range.lowerBound < end else {
            return true
        }
        // Only container syntax (quote and list markers, a task box) can precede nothing.
        guard output[range.lowerBound..<end].allSatisfy(Self.isContainerSyntax) else {
            return false
        }
        let source = SourceBuffer(bytes: Array(output[range.lowerBound..<end]))
        return ContentExtractor(source: source).stripContainers(source.lineRange(0), containers: leaf.containers, isFirstLine: true).isBlankRest
    }

    /// Whether `byte` can be part of a line's container prefixes: quote and list markers, and a task box.
    private static func isContainerSyntax(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: " "), UInt8(ascii: "\t"), UInt8(ascii: ">"), UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+"),
             UInt8(ascii: "."), UInt8(ascii: ")"), UInt8(ascii: "["), UInt8(ascii: "]"), UInt8(ascii: "x"), UInt8(ascii: "X"),
             UInt8(ascii: "0")...UInt8(ascii: "9"):
            true
        default:
            false
        }
    }

    /// Leaves a window may grow to by taking in the next rewritten leaf's.
    static let mergedWindowSize = 1_024

    /// Ranges of leaf indices to re-parse, merged where they overlap up to `mergedWindowSize`; a large one narrowed to the blocks around its edits
    /// inside their containers where it can be (`narrowed(_:groups:)`).
    func windows() -> [VerificationWindow] {
        guard rewritten.contains(true) else {
            return []
        }
        let groups = WindowGroups(level: 0, run: leaves.indices, in: self)
        var windows: [ClosedRange<Int>] = []
        var group = 0
        for index in leaves.indices where rewritten[index] {
            // The group containing the leaf, plus one group on each side past any that are only empty paragraphs: their
            // blank lines leave what's beyond them (a list, indented code) to meet the leaf's group.
            while group + 1 < groups.starts.count, groups.starts[group + 1] <= index {
                group += 1
            }
            let lowerGroup = group > 0 ? max(groups.lastShowing(atOrBefore: group - 1, in: self), 0) : 0
            var lower = groups.starts[lowerGroup]
            // A window can't start right after the first leaf: what follows it decides whether `---` there opens
            // front matter.
            if lower == 1 {
                lower = 0
            }
            let upperGroup = groups.nextShowing(atOrAfter: group + 1, in: self)
            let upper = upperGroup + 1 < groups.starts.count ? groups.starts[upperGroup + 1] - 1 : leaves.count - 1
            // Merged only so far, unless one holds the other (leaves of one long block): each leaf's window is read
            // whole, and windows apart are read side by side.
            let merged = (windows.last?.lowerBound ?? lower)...max(windows.last?.upperBound ?? upper, upper)
            if let last = windows.last, last.upperBound >= lower - 1,
               merged.count <= max(Self.mergedWindowSize, last.count, upper - lower + 1) {
                windows[windows.count - 1] = merged
            } else {
                windows.append(lower...upper)
            }
        }
        return windows.flatMap { window in
            narrowed(window, groups: groups) ?? [VerificationWindow(leaves: window, inside: nil)]
        }
    }

    /// What a leaf's block is at container depth `level`: its container there, its table, or itself. At 0, its top-level
    /// block (its outermost quote or list item).
    enum Group: Equatable {
        case container(UInt64)
        case table(ObjectIdentifier)
        case alone(BlockID)
    }

    static func group(of leaf: Leaf, level: Int) -> Group {
        if level < leaf.containers.frames.count {
            return .container(leaf.containers.frames[level].id)
        }
        if case .tableRow(let row) = leaf.kind {
            return .table(ObjectIdentifier(row.table))
        }
        return .alone(leaf.id)
    }

    /// The index of the last element of sorted `values` that's at most `value`, by binary search.
    static func lastIndex(in values: [Int], notAfter value: Int) -> Int {
        var low = 0
        var high = values.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if values[middle] <= value {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    /// A parsed leaf's content, with links resolved against the whole document's definitions rather than the window's.
    private static func content(of leaf: Leaf, in document: MarkdownDocument, references: ReferenceTable) -> LeafContent {
        var withReferences = document
        withReferences.references = references
        return LeafContentReader.content(of: leaf, in: withReferences)
    }
}

extension MarkdownDocument {
    /// This document parsed again from its own bytes, for when they don't read back as the model it was written from:
    /// the model then follows the file. Leaves whose bytes start where a written leaf's did keep that leaf's identity,
    /// so an editor keeps its place, and tables keep theirs as `tableShapes(of:keptTable:next:)` says.
    func reparsedKeepingIdentities(writtenLeaves: [Leaf]) -> MarkdownDocument {
        let parsed = MarkdownParser.parse(source)
        // Each written leaf's identity and table, by where its bytes start.
        var identities: [Int: (id: BlockID, table: UInt64?)] = [:]
        for leaf in writtenLeaves {
            identities[leaf.bodyRange.lowerBound] = (leaf.id, leaf.kind.tableID)
        }
        var next = max(parsed.identifierWatermark, identifierWatermark)
        var used: Set<BlockID> = []
        let kept = parsed.leaves.map { leaf -> (id: BlockID, table: UInt64?)? in
            guard let written = identities[leaf.bodyRange.lowerBound], used.insert(written.id).inserted else {
                return nil
            }
            return written
        }
        let tables = Self.tableShapes(of: parsed.leaves, keptTable: { kept[$0]?.table }, next: &next)
        let leaves = parsed.leaves.enumerated().map { index, leaf -> Leaf in
            let id: BlockID
            if let written = kept[index] {
                id = written.id
            } else {
                id = BlockID(rawValue: next)
                next += 1
            }
            return Leaf(
                id: id,
                kind: leaf.kind.inTable(from: tables),
                containers: leaf.containers,
                trivia: leaf.trivia,
                body: leaf.body,
                summary: leaf.summary
            )
        }
        return MarkdownDocument(
            source: source,
            leaves: PersistentBTree(leaves),
            references: parsed.references,
            epilogue: parsed.epilogue,
            nextIdentifier: next
        ).rekeyingParsedTexts(parsed.parsedTexts, from: parsed.leaves)
    }
}

extension Leaf {
    var triviaRange: Range<Int> {
        if case .source(let range) = trivia {
            return range
        }
        return 0..<0
    }

    var bodyRange: Range<Int> {
        if case .source(let range) = body {
            return range
        }
        return 0..<0
    }
}

/// Collects whether each window read back, from `concurrentPerform`.
private final class WindowResults: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Bool]

    init(count: Int) {
        storage = Array(repeating: true, count: count)
    }

    func store(_ readsBack: Bool, at index: Int) {
        lock.withLock { storage[index] = readsBack }
    }

    var all: [Bool] {
        lock.withLock { storage }
    }
}
