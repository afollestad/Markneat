@_spi(Benchmarks) import MarkneatEditor
import Foundation

/// Counts layout mistakes between two consecutive frames of the rendered view. Each count should be zero.
struct ArtifactCounts: Codable {
    /// A block on screen in both frames moved by other than the scroll, or the block at the top drifted through a resize
    /// or theme change.
    var anchorJumps = 0
    /// Two mounted blocks overlap, or their order disagrees with the document's, or a block is missing between two on
    /// screen.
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

/// A block that moved in the view by other than its frame meant it to: one of `ArtifactCounts.anchorJumps`.
struct AnchorJump: Codable, Equatable {
    enum Motion: String, Codable {
        case scrolled, relaid
    }

    /// Frames that wait for measuring to settle are scrolls of nothing.
    var motion: Motion
    /// The scenario's frame it happened in, counted from 1.
    var frame = 0
    var item: Int
    /// How far down the view the block moved past where it belonged, in points, or `nil` when it left the screen.
    var drift: Double?
    var widthBefore: Double
    var widthAfter: Double

    var summary: String {
        let move = drift.map { "moved \($0 < 0 ? "up" : "down") \(abs($0)) pt" } ?? "left the screen"
        let cause = motion == .scrolled ? "while scrolling or settling" : "in a resize or restyle"
        return "frame \(frame): block \(item) \(move) \(cause), width \(widthBefore) to \(widthAfter)"
    }
}

/// What checking one frame found.
struct FrameCheck {
    var counts = ArtifactCounts()
    var jumps: [AnchorJump] = []
    /// Whether it compared a block's place with the frame before, so a check that never runs can't pass for one that
    /// found nothing.
    var compared = false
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

    static func check(_ layout: BlockListLayout, after previous: BlockListLayout?, motion: FrameMotion) -> FrameCheck {
        var check = FrameCheck()
        let visible = layout.items.filter { $0.frame.maxY > layout.visible.minY && $0.slotTop < layout.visible.maxY }
        // Each block's place against the last block above it that has height: AppKit snaps a text view's frame to the
        // pixel grid, which can put a row a fraction of a point above the zero-height delimiter row its slot shares, and
        // a row reaching into the header through that delimiter overlaps the header all the same.
        var above: BlockListLayout.Item?
        var sized: BlockListLayout.Item?
        for item in layout.items {
            if let above, let sized {
                // A block missing between two mounted ones is a hole only where it would show: off screen, the view keeps
                // some blocks mounted wherever they are (the ends of a selection, ⌘A's among them).
                let hole = item.item != above.item + 1 && above.frame.maxY < layout.visible.maxY && item.frame.minY > layout.visible.minY
                if hole || item.frame.minY < sized.frame.minY - tolerance {
                    check.counts.outOfOrder += 1
                } else if item.frame.minY < sized.frame.maxY - tolerance {
                    check.counts.overlaps += 1
                }
            }
            above = item
            if item.frame.height > 0 || sized == nil {
                sized = item
            }
        }
        check.counts.blankBands = blankBands(in: layout)
        check.counts.unmeasuredDrawn = visible.filter { !$0.isMeasured }.count
        guard let previous else {
            return check
        }
        check.compared = compare(visible, layout, with: previous, motion: motion, into: &check)
        check.counts.anchorJumps = check.jumps.count
        return check
    }

    private static func compare(
        _ visible: [BlockListLayout.Item],
        _ layout: BlockListLayout,
        with previous: BlockListLayout,
        motion: FrameMotion,
        into check: inout FrameCheck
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
                    check.counts.flicker += 1
                }
                let moved = (item.frame.minY - layout.visible.minY) - (earlier.frame.minY - previous.visible.minY)
                if abs(moved + delta) > tolerance {
                    check.jumps.append(jump(.scrolled, of: item.item, by: moved + delta, layout, after: previous))
                }
            }
            return compared
        case .relaid:
            return compareAnchor(layout, with: previous, into: &check)
        case .jumped, .edited:
            return false
        }
    }

    /// Through a resize or restyle, the view stays as far into the block at its top as before, or at its bottom edge
    /// when the block got shorter than that, except where the view sits at either end and can't move to keep it.
    private static func compareAnchor(_ layout: BlockListLayout, with previous: BlockListLayout, into check: inout FrameCheck) -> Bool {
        // The block the editor holds still (`captureAnchor`): the first with half a point or more of its slot below the
        // view's top, by the index's exact heights, where frames snapped to the pixel grid would disagree near that
        // edge. A resize can still move the top a fraction of a point (to the backing's grid) before the editor takes
        // its anchor, so a sliver within that of half a point can pick the other block.
        guard let top = previous.items.first(where: { $0.slotBottom - previous.visible.minY >= tolerance }),
              layout.visible.minY > tolerance, layout.visible.maxY < layout.documentHeight - tolerance else {
            return false
        }
        // Not mounted any more means it left the screen: the worst drift there is.
        guard let now = layout.items.first(where: { $0.item == top.item }) else {
            check.jumps.append(jump(.relaid, of: top.item, by: nil, layout, after: previous))
            return true
        }
        let expected = min(previous.visible.minY - top.slotTop, now.slotBottom - now.slotTop)
        let drift = expected - (layout.visible.minY - now.slotTop)
        if abs(drift) > tolerance {
            check.jumps.append(jump(.relaid, of: top.item, by: drift, layout, after: previous))
        }
        return true
    }

    private static func jump(
        _ motion: AnchorJump.Motion,
        of item: Int,
        by drift: CGFloat?,
        _ layout: BlockListLayout,
        after previous: BlockListLayout
    ) -> AnchorJump {
        AnchorJump(
            motion: motion,
            item: item,
            drift: drift.map { Percentiles.round($0) },
            widthBefore: previous.visible.width,
            widthAfter: layout.visible.width
        )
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
