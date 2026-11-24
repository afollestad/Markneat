import Foundation

extension Writer {
    /// Parses the written text around every leaf that wasn't copied byte for byte and compares it with the model,
    /// marking the leaves of any window that reads back differently `unverified`; returns whether all read back. A
    /// leaf's own text is checked as it's rendered; this catches what only shows in context: a separator that lets a
    /// block merge into its neighbor, a list that swallows the block after it, a marker that opens a different container.
    ///
    /// A window runs from the start of the top-level block (or list item) before a rewritten leaf's to the end of the
    /// one after it, where every container opens and a parse can begin cleanly. Structure is compared for every leaf in
    /// it; content only where it could have changed (`Body.lines`), since copied text can only change in structure.
    mutating func verifyRewrittenLeaves(references: ReferenceTable) -> Bool {
        var allReadBack = true
        for window in windows() {
            let start = windowStart(at: leaves[window.lowerBound])
            // The last window takes in what follows the last leaf, which could read as a block of its own.
            let end = window.upperBound == leaves.count - 1 ? output.count : leaves[window.upperBound].bodyRange.upperBound
            // A leading blank line keeps a window starting with `---` from reading as front matter.
            let prefix: [UInt8] = window.lowerBound > 0 ? lineEnding : []
            let parsed = MarkdownParser.parse(SourceBuffer(bytes: prefix + output[start..<end]))
            let expected = BlockSignature.sequence(expectedBlocks(in: window))
            let parsedLeaves = Array(parsed.leaves)
            let actual = BlockSignature.sequence(
                parsedLeaves.map { BlockSignature.Block(kind: $0.kind, containers: $0.containers, content: nil) },
                parsed: true
            )
            var readsBack = expected.map(\.structure) == actual.map(\.structure)
            for (offset, signature) in expected.enumerated() where readsBack {
                guard let model = signature.content else {
                    continue
                }
                let content = Self.content(of: parsedLeaves[offset], in: parsed, references: references)
                readsBack = BlockSignature.describe(content, kind: parsedLeaves[offset].kind).readsBack(as: model)
            }
            if !readsBack {
                allReadBack = false
                unverified.formUnion(window.filter { rewritten[$0] }.map { leaves[$0].id })
            }
        }
        return allReadBack
    }

    /// The blocks the model says window `window`'s leaves are, as `verifyRewrittenLeaves` compares them with the file: a
    /// method of its own, as a closure in that mutating one copies the writer at every leaf.
    private func expectedBlocks(in window: ClosedRange<Int>) -> [BlockSignature.Block] {
        window.map { index in
            var content: LeafContent?
            if comparesContent[index] {
                // As it was written (`regenerated`).
                content = settledContent[leaves[index].id] ?? LeafContentReader.content(of: document.leaves[index], in: document)
            } else if leaves[index].kind == .paragraph, isBlank(leaves[index]) {
                // An empty paragraph kept from an earlier save: its blank line (or bare marker) reads as nothing.
                content = .inline(.empty)
            }
            // The paragraph the file reads a definition an edit left unfinished as.
            if case .raw = leaves[index].kind, let paragraph = MarkdownDocument.paragraphText(
                ofUnreadDefinition: leaves[index].kind,
                content: LeafContentReader.content(of: document.leaves[index], in: document)
            ) {
                return BlockSignature.Block(
                    kind: .paragraph,
                    containers: leaves[index].containers,
                    content: comparesContent[index] ? .inline(paragraph) : nil
                )
            }
            return BlockSignature.Block(kind: leaves[index].kind, containers: leaves[index].containers, content: content)
        }
    }

    /// Where a window starting at `leaf` begins: at the marker line of an item opening on its own line before it, or
    /// else its body. The separator lines before belong to the block before, whose quotes they'd reopen on their own.
    private func windowStart(at leaf: Leaf) -> Int {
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
    private func isBlank(_ leaf: Leaf) -> Bool {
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

    /// Ranges of leaf indices to re-parse, merged where they overlap.
    private func windows() -> [ClosedRange<Int>] {
        guard rewritten.contains(true) else {
            return []
        }
        var groupStarts: [Int] = []
        for index in leaves.indices where index == 0 || Self.group(of: leaves[index - 1]) != Self.group(of: leaves[index]) {
            groupStarts.append(index)
        }
        var windows: [ClosedRange<Int>] = []
        for index in leaves.indices where rewritten[index] {
            // The group containing the leaf, plus one group on each side past any that are only empty paragraphs: their
            // blank lines leave what's beyond them (a list, indented code) to meet the leaf's group.
            let group = Self.lastIndex(in: groupStarts, notAfter: index)
            var lowerGroup = max(group - 1, 0)
            while lowerGroup > 0, isBlankGroup(lowerGroup, starts: groupStarts) {
                lowerGroup -= 1
            }
            var lower = groupStarts[lowerGroup]
            // A window can't start right after the first leaf: what follows it decides whether `---` there opens
            // front matter.
            if lower == 1 {
                lower = 0
            }
            var upperGroup = group + 1
            while upperGroup < groupStarts.count, isBlankGroup(upperGroup, starts: groupStarts) {
                upperGroup += 1
            }
            let upper = upperGroup + 1 < groupStarts.count ? groupStarts[upperGroup + 1] - 1 : leaves.count - 1
            if let last = windows.last, last.upperBound >= lower - 1 {
                windows[windows.count - 1] = last.lowerBound...max(last.upperBound, upper)
            } else {
                windows.append(lower...upper)
            }
        }
        return windows
    }

    /// Whether group `group` holds only empty paragraphs, written as blank lines.
    private func isBlankGroup(_ group: Int, starts: [Int]) -> Bool {
        let end = group + 1 < starts.count ? starts[group + 1] : leaves.count
        return (starts[group]..<end).allSatisfy { leaves[$0].kind == .paragraph && isBlank(leaves[$0]) }
    }

    /// What a leaf's top-level block is: its outermost quote or list item, its table, or itself.
    private enum Group: Equatable {
        case container(UInt64)
        case table(ObjectIdentifier)
        case alone(BlockID)
    }

    private static func group(of leaf: Leaf) -> Group {
        if let frame = leaf.containers.frames.first {
            return .container(frame.id)
        }
        if case .tableRow(let row) = leaf.kind {
            return .table(ObjectIdentifier(row.table))
        }
        return .alone(leaf.id)
    }

    /// The index of the last element of sorted `values` that's at most `value`, by binary search.
    private static func lastIndex(in values: [Int], notAfter value: Int) -> Int {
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
        )
    }
}

private extension Leaf {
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
