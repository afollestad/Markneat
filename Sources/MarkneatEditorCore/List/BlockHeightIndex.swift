import Foundation
import MarkneatKit

/// Every display item's height, in a B-tree whose summaries make an item's position, the item at a position, and the
/// document's height O(log n) at any size.
///
/// Heights are stored in em, as `gap` em above the block, `fixed` em of its padding and the lines that don't wrap (its
/// first; all of code's and front matter's), and `area` em² of text that wraps across the column, so an item is
/// `pointsPerEm · (gap + line · fixed - spacing) + pointsPerEm² · line · character · area / width` tall, where `line`,
/// `character`, and `spacing` are its text's `scales`: a block is stored as if its last line had spacing below it too,
/// as its others do, so it scales with the line pitch, and that spacing comes off once per item, each segment of a long
/// block being laid out on its own (except a table row's, `endsSpaced`). A resize, text size change, or a change of
/// fonts or line spacing only sets `width`, `pointsPerEm`, or `scales`: every item rescales at once instead of the whole
/// index being rebuilt on each frame, and the items on screen are then measured exactly. Each but a resize of the view
/// (the window's, a panel shown or hidden) also calls `relayOut()` (a change of the column width setting does), as a
/// measured height is then a guess.
nonisolated package struct BlockHeightIndex {
    package private(set) var entries: PersistentBTree<HeightEntry>
    /// One em, in points: the body text size.
    package var pointsPerEm: Double
    /// The column's width, in points, that wrapping text shares.
    package var width: Double
    /// How tall each sort of text's lines run, and how wide its characters, against what estimates assume.
    package var scales: TextScales
    /// Counts the changes of look that lay text out anew (`relayOut()`): only an item measured since the last is exact.
    package private(set) var layout: UInt32 = 1

    package init(entries: PersistentBTree<HeightEntry>, pointsPerEm: Double, width: Double, scales: TextScales = .assumed) {
        self.entries = entries
        self.pointsPerEm = pointsPerEm
        self.width = max(width, 1)
        self.scales = scales
    }

    /// Far below a pixel, and far above the rounding error of summing a few million heights.
    package static let edgeTolerance = 1e-6

    package var count: Int { entries.count }
    package var leafCount: Int { entries.summary.leaves }
    package var totalHeight: Double { height(of: entries.summary) }

    package func height(of summary: HeightSummary) -> Double {
        let text = (scales.line * summary.fixed - scales.spacing * summary.roles).sum()
        let wrapping = (scales.line * scales.character * summary.area).sum()
        return pointsPerEm * (summary.gap + text) + pointsPerEm * pointsPerEm * wrapping / width
    }

    /// The top of item `index`'s slot, its gap included.
    package func y(ofItem index: Int) -> Double {
        height(of: entries.prefixSummary(upTo: index))
    }

    /// Item `index`'s slot: its gap and block.
    package func height(ofItem index: Int) -> Double {
        height(of: entries[index].treeSummary)
    }

    package func gap(ofItem index: Int) -> Double {
        entries[index].gap * pointsPerEm
    }

    package func isMeasured(_ index: Int) -> Bool {
        isMeasured(entries[index])
    }

    package func isMeasured(_ entry: HeightEntry) -> Bool {
        entry.layout == layout
    }

    /// Takes every item's height for an estimate, as text is laid out anew (another font, text size, line spacing, or
    /// column width setting): `scales` and `width` bring each near its new height, and only a measurement makes it
    /// exact again.
    package mutating func relayOut() {
        layout &+= 1
        if layout == HeightEntry.estimated {
            layout = 1
        }
    }

    /// The item whose slot holds `position`, clamped to the first or last item. A position on a slot's top edge is that
    /// slot's, within `edgeTolerance`: `y(ofItem:)` sums the same heights in another order, so its result can land a
    /// rounding error above the edge, and the item above would be taken for the one starting there.
    package func item(at position: Double) -> Int {
        guard count > 0, position > 0 else {
            return 0
        }
        return entries.firstIndex { height(of: $0) > position + Self.edgeTolerance }?.index ?? count - 1
    }

    /// The leaf item `index` shows (a segment of).
    package func leaf(ofItem index: Int) -> Int {
        entries.prefixSummary(upTo: index + 1).leaves - 1
    }

    /// The first item of leaf `leaf`.
    package func firstItem(ofLeaf leaf: Int) -> Int {
        entries.firstIndex { $0.leaves > leaf }?.index ?? max(count - 1, 0)
    }

    /// Replaces the items in `range` with `replacement`, as an edit replaces leaves: as many in place, each node over
    /// them copied and totalled once; otherwise O(log n) for each item, or the tree rebuilt once it's a sixteenth of it
    /// (`PersistentBTree.replaceSubrange`).
    package mutating func replace(_ range: Range<Int>, with replacement: [HeightEntry]) {
        entries.replaceSubrange(range, with: replacement)
    }

    /// Changes the gap above item `index`, as when the block before it changed kind, keeping its block's height.
    package mutating func setGap(item index: Int, to gap: Double) {
        entries[index].gap = gap
    }

    /// Takes the heights of the items in `range` for estimates again, as what they were laid out in changed (their
    /// table's columns), so measuring comes back to them: in one pass, not an item at a time, which copies a path of the
    /// tree for each.
    package mutating func forgetMeasured(in range: Range<Int>) {
        guard !range.isEmpty else {
            return
        }
        let current = entries.elements(in: range)
        guard current.contains(where: isMeasured) else {
            return
        }
        entries.replaceSubrange(range, with: current.map { entry in
            var entry = entry
            entry.layout = HeightEntry.estimated
            return entry
        })
    }

    /// Records item `index`'s block as laid out: `blockHeight` tall, of which `firstLine` doesn't wrap. Exact at the
    /// current `em`, `width`, and `scales`; another width rescales only the rest.
    package mutating func setMeasured(item index: Int, blockHeight: Double, firstLine: Double) {
        var entry = entries[index]
        if blockHeight <= 0 {
            // No line to scale, nor a last line's spacing to take off, which would leave the item less than nothing.
            entry.role = .other
        }
        let role = entry.role.rawValue
        let line = scales.line[role]
        let wrapping = max(blockHeight - firstLine, 0)
        // The spacing the last line lacks, counted back in with the lines that don't wrap: it doesn't grow with the
        // column's width or the em squared, as wrapping text does.
        let fixed = blockHeight - wrapping + (entry.endsSpaced ? 0 : scales.spacing[role] * pointsPerEm)
        entry.fixed = fixed / (pointsPerEm * line)
        entry.area = wrapping * width / (pointsPerEm * pointsPerEm * line * scales.character[role])
        entry.layout = layout
        entries[index] = entry
    }
}

/// One display item's share of the list's height (`BlockHeightIndex`).
nonisolated package struct HeightEntry: BTreeElement {
    /// The gap above the item, in em, which places the item's view below it.
    package var gap: Double
    /// Em of padding and the lines that don't wrap (the first; all of code's and front matter's), in lines of `role`'s
    /// text as estimates assume them, the spacing below a block's last line included.
    package var fixed: Double
    /// Em² of text past the lines that don't wrap, which wraps across the column, likewise.
    package var area: Double
    /// The `BlockHeightIndex.layout` the height was measured in, or `estimated`. Declared before the one-byte fields,
    /// so an entry packs into 32 bytes: a 100 MB document holds millions.
    package var layout = HeightEntry.estimated
    /// Which text's lines and characters the item's height scales with (`TextScales`).
    package var role: TextRole
    /// Whether this is a leaf's first or only segment.
    package var startsLeaf: Bool
    /// Whether the block's height ends past the spacing below its last line, as a table row's does, measured down to
    /// where its cells end (`BlockMeasurer`): there's no spacing to take off.
    package var endsSpaced = false

    /// No layout's: a height from an estimate rather than from laying the item out.
    package static let estimated: UInt32 = 0

    package var treeSummary: HeightSummary {
        var fixed = SIMD4<Double>.zero
        var area = SIMD4<Double>.zero
        var roles = SIMD4<Double>.zero
        fixed[role.rawValue] = self.fixed
        area[role.rawValue] = self.area
        roles[role.rawValue] = endsSpaced ? 0 : 1
        return HeightSummary(fixed: fixed, area: area, roles: roles, gap: gap, items: 1, leaves: startsLeaf ? 1 : 0)
    }
}

/// Items' heights summed apart by `TextRole`, each lane scaled by its own `TextScales` entry.
nonisolated package struct HeightSummary: BTreeSummary {
    package var fixed: SIMD4<Double>
    package var area: SIMD4<Double>
    /// How many items of each role whose last line has no spacing below it.
    package var roles: SIMD4<Double>
    package var gap: Double
    package var items: Int
    package var leaves: Int

    package static let zero = HeightSummary(fixed: .zero, area: .zero, roles: .zero, gap: 0, items: 0, leaves: 0)

    package static func + (lhs: HeightSummary, rhs: HeightSummary) -> HeightSummary {
        HeightSummary(
            fixed: lhs.fixed + rhs.fixed,
            area: lhs.area + rhs.area,
            roles: lhs.roles + rhs.roles,
            gap: lhs.gap + rhs.gap,
            items: lhs.items + rhs.items,
            leaves: lhs.leaves + rhs.leaves
        )
    }
}
