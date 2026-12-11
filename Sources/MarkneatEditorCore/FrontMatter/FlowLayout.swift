import SwiftUI

/// Lays its subviews out in rows, left to right, starting a new row when the next wouldn't fit, with `spacing` between
/// them across and down, each centered down its row. A subview wider than the row is proposed the row's width.
public struct FlowLayout: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat) {
        self.spacing = spacing
    }

    public struct Cache {
        /// Each subview's ideal size: measuring a SwiftUI subview isn't free, and every placement would repeat it.
        package var sizes: [CGSize]?
    }

    public func makeCache(subviews: Subviews) -> Cache {
        Cache()
    }

    public func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = nil
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let frames = arrange(subviews, in: proposal.width ?? .infinity, cache: &cache)
        let widest = frames.map(\.maxX).max() ?? 0
        let width = proposal.width.map { $0.isFinite ? $0 : widest } ?? widest
        return CGSize(width: width, height: frames.map(\.maxY).max() ?? 0)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let frames = arrange(subviews, in: bounds.width, cache: &cache)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat, cache: inout Cache) -> [CGRect] {
        let sizes = cache.sizes ?? subviews.map { $0.sizeThatFits(.unspecified) }
        cache.sizes = sizes
        var frames: [CGRect] = []
        var origin = CGPoint.zero
        var rowStart = 0
        var rowHeight: CGFloat = 0
        for size in sizes {
            let size = CGSize(width: min(size.width, width), height: size.height)
            if origin.x > 0, origin.x + size.width > width {
                center(&frames[rowStart...], in: rowHeight)
                origin = CGPoint(x: 0, y: origin.y + rowHeight + spacing)
                rowStart = frames.count
                rowHeight = 0
            }
            frames.append(CGRect(origin: origin, size: size))
            origin.x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        center(&frames[rowStart...], in: rowHeight)
        return frames
    }

    private func center(_ row: inout ArraySlice<CGRect>, in height: CGFloat) {
        for index in row.indices {
            row[index].origin.y += ((height - row[index].height) / 2).rounded()
        }
    }
}
