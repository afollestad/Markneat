@_spi(Benchmarks) import MarkneatEditor
import Foundation

/// Counts layout mistakes between two consecutive frames of the rendered view. Each count should be zero.
struct ArtifactCounts: Codable {
    /// A block on screen in both frames moved by other than the scroll, or the block at the top drifted through a resize
    /// or theme change.
    var anchorJumps = 0
    /// Two mounted blocks overlap, or their order disagrees with the document's.
    var overlaps = 0
    var outOfOrder = 0
    /// Part of the visible document covered by no block or gap.
    var blankBands = 0
    /// A visible block shown with an estimated height.
    var unmeasuredDrawn = 0
    /// A block on screen in both frames that was remounted into another view.
    var flicker = 0

    var total: Int { anchorJumps + overlaps + outOfOrder + blankBands + unmeasuredDrawn + flicker }

    static func += (lhs: inout ArtifactCounts, rhs: ArtifactCounts) {
        lhs = lhs + rhs
    }

    static func + (lhs: ArtifactCounts, rhs: ArtifactCounts) -> ArtifactCounts {
        ArtifactCounts(
            anchorJumps: lhs.anchorJumps + rhs.anchorJumps,
            overlaps: lhs.overlaps + rhs.overlaps,
            outOfOrder: lhs.outOfOrder + rhs.outOfOrder,
            blankBands: lhs.blankBands + rhs.blankBands,
            unmeasuredDrawn: lhs.unmeasuredDrawn + rhs.unmeasuredDrawn,
            flicker: lhs.flicker + rhs.flicker
        )
    }
}

/// How the frame between two snapshots was meant to move the content.
enum FrameMotion {
    /// Scrolled by this many points: every block on screen in both frames moves up by exactly that.
    case scrolled(CGFloat)
    /// Resized or restyled: the block at the top stays put; the rest may rewrap.
    case relaid
    /// Jumped elsewhere, so the two frames share nothing to compare.
    case jumped
    /// Typed into: the edited block grows or splits and the view follows the caret, so no block's place is fixed; only
    /// the layout itself is checked.
    case edited
}

enum LayoutArtifacts {
    static let tolerance: CGFloat = 0.5

    /// The frame's artifacts, and whether it compared a block's place with the frame before, so a check that never
    /// runs can't pass for one that found nothing.
    static func check(_ layout: BlockListLayout, after previous: BlockListLayout?, motion: FrameMotion) -> (ArtifactCounts, compared: Bool) {
        var counts = ArtifactCounts()
        let visible = layout.items.filter { $0.frame.maxY > layout.visible.minY && $0.slotTop < layout.visible.maxY }
        for (above, below) in zip(layout.items, layout.items.dropFirst()) {
            // Within the tolerance as for overlaps: AppKit snaps a text view's frame to the pixel grid, which can put a
            // row a fraction of a point above the zero-height delimiter row its slot shares.
            if below.item != above.item + 1 || below.frame.minY < above.frame.minY - tolerance {
                counts.outOfOrder += 1
            } else if below.frame.minY < above.frame.maxY - tolerance {
                counts.overlaps += 1
            }
        }
        counts.blankBands = blankBands(in: layout)
        counts.unmeasuredDrawn = visible.filter { !$0.isMeasured }.count
        guard let previous else {
            return (counts, false)
        }
        let compared = compare(visible, layout, with: previous, motion: motion, into: &counts)
        return (counts, compared)
    }

    private static func compare(
        _ visible: [BlockListLayout.Item],
        _ layout: BlockListLayout,
        with previous: BlockListLayout,
        motion: FrameMotion,
        into counts: inout ArtifactCounts
    ) -> Bool {
        let before = Dictionary(uniqueKeysWithValues: previous.items.map { ($0.item, $0) })
        let wasVisible = { (item: BlockListLayout.Item) in item.frame.maxY > previous.visible.minY && item.slotTop < previous.visible.maxY }
        switch motion {
        case .scrolled(let delta):
            var compared = false
            for item in visible {
                guard let earlier = before[item.item], wasVisible(earlier) else {
                    continue
                }
                compared = true
                if earlier.view != item.view {
                    counts.flicker += 1
                }
                let moved = (item.frame.minY - layout.visible.minY) - (earlier.frame.minY - previous.visible.minY)
                if abs(moved + delta) > tolerance {
                    counts.anchorJumps += 1
                }
            }
            return compared
        case .relaid:
            return compareAnchor(layout, with: previous, into: &counts)
        case .jumped, .edited:
            return false
        }
    }

    /// Through a resize or restyle, the view stays as far into the block at its top as before, or at its bottom edge
    /// when the block got shorter than that, except where the view sits at either end and can't move to keep it.
    private static func compareAnchor(_ layout: BlockListLayout, with previous: BlockListLayout, into counts: inout ArtifactCounts) -> Bool {
        // A block whose bottom is at the view's top (within the tolerance) is gone from view; the editor's anchor is the
        // block after it, and that's the one to hold still.
        guard let top = previous.items.first(where: { $0.frame.maxY > previous.visible.minY + tolerance }),
              layout.visible.minY > tolerance, layout.visible.maxY < layout.documentHeight - tolerance else {
            return false
        }
        // Not mounted any more means it left the screen: the worst drift there is.
        guard let now = layout.items.first(where: { $0.item == top.item }) else {
            counts.anchorJumps += 1
            return true
        }
        let expected = min(previous.visible.minY - top.slotTop, now.frame.maxY - now.slotTop)
        if abs((layout.visible.minY - now.slotTop) - expected) > tolerance {
            counts.anchorJumps += 1
        }
        return true
    }

    /// Stretches of the visible document no block or gap covers.
    private static func blankBands(in layout: BlockListLayout) -> Int {
        let top = max(layout.visible.minY, layout.contentTop)
        let bottom = min(layout.visible.maxY, layout.contentBottom)
        guard bottom > top else {
            return 0
        }
        var covered = top
        var bands = 0
        for item in layout.items where item.frame.maxY > top {
            if item.slotTop > covered + tolerance, item.slotTop < bottom {
                bands += 1
            }
            covered = max(covered, item.frame.maxY)
            if covered >= bottom {
                break
            }
        }
        return covered < bottom - tolerance ? bands + 1 : bands
    }
}
