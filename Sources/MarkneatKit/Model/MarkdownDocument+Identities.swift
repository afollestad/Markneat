import Foundation

extension MarkdownDocument {
    /// This document, freshly parsed, with `previous`'s block identities on every leaf whose Markdown reads the same,
    /// in order. A reload or a commit from source mode then changes only the blocks that changed: the rendered view
    /// keeps its place, its measured heights, and the caret's block, and undo and selections keep pointing at them.
    ///
    /// Leaves match on their kind and source bytes: first the unchanged runs at either end, compared byte for byte,
    /// then the rest in order (`Middle`), by a hash of each. Only leaves that still point into their source are
    /// compared, so `previous`'s unsaved edits never match. Every other leaf gets an identity above both documents'
    /// counters, so none can collide with an adopted one; tables keep theirs as `tableShapes(of:keptTable:next:)` says.
    /// It reads every byte of both documents, so a whole file's worth runs off the main actor
    /// (`adoptingIdentitiesInBackground(from:)`).
    public func adoptingIdentities(from previous: MarkdownDocument) -> MarkdownDocument {
        let old = previous.leaves.elements(in: previous.leaves.indices)
        var new = leaves.elements(in: leaves.indices)
        // The old leaf each new one reads the same as, by index.
        var matches = [Int?](repeating: nil, count: new.count)
        var prefix = 0
        while prefix < old.count, prefix < new.count, sameSource(old[prefix], in: previous, as: new[prefix]) {
            matches[prefix] = prefix
            prefix += 1
        }
        var oldEnd = old.count
        var newEnd = new.count
        while oldEnd > prefix, newEnd > prefix, sameSource(old[oldEnd - 1], in: previous, as: new[newEnd - 1]) {
            matches[newEnd - 1] = oldEnd - 1
            oldEnd -= 1
            newEnd -= 1
        }
        var oldKeys = [Int?](repeating: nil, count: old.count)
        var newKeys = [Int?](repeating: nil, count: new.count)
        for index in prefix..<oldEnd {
            oldKeys[index] = previous.identityKey(of: old[index])
        }
        for index in prefix..<newEnd {
            newKeys[index] = identityKey(of: new[index])
        }
        let middle = Middle(old: prefix..<oldEnd, new: prefix..<newEnd)
        for (newIndex, oldIndex) in middle.matches(oldKeys: oldKeys, newKeys: newKeys, where: { oldIndex, newIndex in
            oldKeys[oldIndex] == newKeys[newIndex] && sameSource(old[oldIndex], in: previous, as: new[newIndex])
        }) {
            matches[newIndex] = oldIndex
        }
        var next = max(identifierWatermark, previous.identifierWatermark)
        let tables = Self.tableShapes(of: new, keptTable: { matches[$0].flatMap { old[$0].kind.tableID } }, next: &next)
        for index in new.indices {
            let id = matches[index].map { old[$0].id } ?? BlockID(rawValue: next)
            if matches[index] == nil {
                next += 1
            }
            let leaf = new[index]
            new[index] = Leaf(
                id: id,
                kind: leaf.kind.inTable(from: tables),
                containers: leaf.containers,
                trivia: leaf.trivia,
                body: leaf.body,
                summary: leaf.summary
            )
        }
        return MarkdownDocument(source: source, leaves: PersistentBTree(new), references: references, epilogue: epilogue, nextIdentifier: next)
            .rekeyingParsedTexts(parsedTexts, from: leaves)
    }

    /// Kinds as identity compares them: a table row by its role and its table's columns, not the table's identity, which
    /// a parse numbers along with lists and quotes, so that one more of those above a table renumbers it.
    private static func sameKind(_ old: LeafKind, _ new: LeafKind) -> Bool {
        if case .tableRow(let oldRow) = old, case .tableRow(let newRow) = new {
            return oldRow.role == newRow.role && oldRow.table.alignments == newRow.table.alignments
        }
        return old == new
    }

    /// New table identities for `leaves`, a fresh parse's, by the parse's: each table takes the identity of the table the
    /// first of its rows to keep an old row's identity was in (`keptTable`, by leaf index), so what the editor keeps by
    /// table (how far it's scrolled sideways) stays with it, unless an earlier table took it; any other takes one from
    /// `next`. A parse numbers tables along with lists and quotes from the same start, so one kept as parsed could
    /// share an identity another table kept from before.
    static func tableShapes(of leaves: some Sequence<Leaf>, keptTable: (Int) -> UInt64?, next: inout UInt64) -> [UInt64: TableShape] {
        var order: [TableShape] = []
        var kept: [UInt64: UInt64] = [:]
        for (index, leaf) in leaves.enumerated() {
            guard case .tableRow(let row) = leaf.kind else {
                continue
            }
            if order.last?.id != row.table.id {
                order.append(row.table)
            }
            if kept[row.table.id] == nil, let table = keptTable(index) {
                kept[row.table.id] = table
            }
        }
        var taken: Set<UInt64> = []
        var shapes: [UInt64: TableShape] = [:]
        for table in order where shapes[table.id] == nil {
            let id: UInt64
            if let old = kept[table.id], taken.insert(old).inserted {
                id = old
            } else {
                id = next
                next += 1
            }
            shapes[table.id] = TableShape(id: id, alignments: table.alignments)
        }
        return shapes
    }

    /// `adoptingIdentities(from:)` on a background thread, or this document as it is with nothing to adopt from.
    @concurrent
    public func adoptingIdentitiesInBackground(from previous: MarkdownDocument?) async -> MarkdownDocument {
        previous.map { adoptingIdentities(from: $0) } ?? self
    }

    /// A hash of a clean leaf's kind and source bytes, or `nil` for an edited leaf, which has no bytes to compare.
    private func identityKey(of leaf: Leaf) -> Int? {
        guard case .source(let range) = leaf.body else {
            return nil
        }
        var hasher = Hasher()
        if case .tableRow(let row) = leaf.kind {
            hasher.combine(row.role)
            hasher.combine(row.table.alignments)
        } else {
            hasher.combine(leaf.kind)
        }
        hasher.combine(range.count)
        source.bytes[range].withContiguousStorageIfAvailable { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        return hasher.finalize()
    }

    /// Whether `old`, a leaf of `previous`, reads the same as `new`, one of this document's: both clean, of one kind,
    /// with the same source bytes.
    private func sameSource(_ old: Leaf, in previous: MarkdownDocument, as new: Leaf) -> Bool {
        guard Self.sameKind(old.kind, new.kind), case .source(let oldRange) = old.body, case .source(let newRange) = new.body,
              oldRange.count == newRange.count else {
            return false
        }
        let equal = previous.source.bytes[oldRange].withContiguousStorageIfAvailable { oldBytes in
            source.bytes[newRange].withContiguousStorageIfAvailable { newBytes in
                oldBytes.isEmpty || memcmp(oldBytes.baseAddress, newBytes.baseAddress, oldBytes.count) == 0
            }
        }
        return (equal ?? nil) ?? previous.source.bytes[oldRange].elementsEqual(source.bytes[newRange])
    }
}

extension LeafKind {
    /// This kind, a table row of a table `shapes` renumbers (`MarkdownDocument.tableShapes(of:keptTable:next:)`), in
    /// that table's new shape.
    func inTable(from shapes: [UInt64: TableShape]) -> LeafKind {
        guard case .tableRow(let row) = self, let shape = shapes[row.table.id] else {
            return self
        }
        return .tableRow(TableRowInfo(table: shape, role: row.role))
    }
}

extension PersistentBTree {
    /// Whether the two share their root: the same tree, as when a document comes back unchanged.
    public func isIdentical(to other: PersistentBTree) -> Bool {
        root === other.root
    }
}

/// The changed middle of two leaf sequences, matched as a patience diff: leaves whose key is unique on both sides anchor
/// the longest run that stays in order, and the gaps between anchors match greedily in order. Greedy matching alone
/// would let one moved block pull every block after it out of the match.
private struct Middle {
    let old: Range<Int>
    let new: Range<Int>

    func matches(oldKeys: [Int?], newKeys: [Int?], where equal: (Int, Int) -> Bool) -> [(Int, Int)] {
        var oldCounts: [Int: Int] = [:]
        var newCounts: [Int: Int] = [:]
        var oldByKey: [Int: Int] = [:]
        for index in old {
            if let key = oldKeys[index] {
                oldCounts[key, default: 0] += 1
                oldByKey[key] = index
            }
        }
        for index in new {
            if let key = newKeys[index] {
                newCounts[key, default: 0] += 1
            }
        }
        let pairs = new.compactMap { newIndex -> (Int, Int)? in
            guard let key = newKeys[newIndex], oldCounts[key] == 1, newCounts[key] == 1, let oldIndex = oldByKey[key],
                  equal(oldIndex, newIndex) else {
                return nil
            }
            return (newIndex, oldIndex)
        }
        let anchors = Self.longestIncreasing(pairs)
        var result: [(Int, Int)] = []
        var oldStart = old.lowerBound
        var newStart = new.lowerBound
        for anchor in anchors + [(new.upperBound, old.upperBound)] {
            result += Self.greedy(old: oldStart..<anchor.1, new: newStart..<anchor.0, oldKeys: oldKeys, newKeys: newKeys, equal: equal)
            if anchor.0 < new.upperBound {
                result.append(anchor)
            }
            oldStart = anchor.1 + 1
            newStart = anchor.0 + 1
        }
        return result
    }

    /// The longest run of `pairs` (in new order) whose old indices also rise, by patience sorting.
    private static func longestIncreasing(_ pairs: [(Int, Int)]) -> [(Int, Int)] {
        var tails: [Int] = []
        var previous = [Int](repeating: -1, count: pairs.count)
        for (index, pair) in pairs.enumerated() {
            var low = 0
            var high = tails.count
            while low < high {
                let mid = (low + high) / 2
                if pairs[tails[mid]].1 < pair.1 {
                    low = mid + 1
                } else {
                    high = mid
                }
            }
            previous[index] = low > 0 ? tails[low - 1] : -1
            if low == tails.count {
                tails.append(index)
            } else {
                tails[low] = index
            }
        }
        var run: [(Int, Int)] = []
        var index = tails.last ?? -1
        while index >= 0 {
            run.append(pairs[index])
            index = previous[index]
        }
        return run.reversed()
    }

    private static func greedy(old: Range<Int>, new: Range<Int>, oldKeys: [Int?], newKeys: [Int?], equal: (Int, Int) -> Bool) -> [(Int, Int)] {
        guard !old.isEmpty, !new.isEmpty else {
            return []
        }
        var candidates: [Int: [Int]] = [:]
        for index in old {
            if let key = oldKeys[index] {
                candidates[key, default: []].append(index)
            }
        }
        var result: [(Int, Int)] = []
        var lastOld = old.lowerBound - 1
        // Where each key's list resumes: matches only move forward, so a candidate passed over is never needed again, and
        // a thousand identical blocks cost a thousand steps, not a million.
        var cursors: [Int: Int] = [:]
        for newIndex in new {
            guard let key = newKeys[newIndex], let list = candidates[key] else {
                continue
            }
            var cursor = cursors[key] ?? 0
            while cursor < list.count, list[cursor] <= lastOld {
                cursor += 1
            }
            if cursor < list.count, equal(list[cursor], newIndex) {
                result.append((newIndex, list[cursor]))
                lastOld = list[cursor]
                cursor += 1
            }
            cursors[key] = cursor
        }
        return result
    }
}
