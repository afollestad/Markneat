import AppKit
import MarkneatKit

/// What the canvas draws beside the mounted blocks (`BlockChrome`): quote bars, list markers, and task boxes.
extension BlockListView {
    /// One bar per run of a quote's blocks: each block's piece meets the next one's, and drawn apart, their rounded ends
    /// would notch the bar at every gap.
    static func joiningQuoteBars(_ chrome: [BlockChrome]) -> [BlockChrome] {
        var bars: [NSRect] = []
        var others: [BlockChrome] = []
        for item in chrome {
            if case .quoteBar(let rect) = item {
                bars.append(rect)
            } else {
                others.append(item)
            }
        }
        bars.sort { ($0.minX, $0.minY) < ($1.minX, $1.minY) }
        var joined: [NSRect] = []
        for bar in bars {
            if let last = joined.last, last.minX == bar.minX, bar.minY <= last.maxY + 0.5 {
                joined[joined.count - 1] = last.union(bar)
            } else {
                joined.append(bar)
            }
        }
        return joined.map(BlockChrome.quoteBar) + others
    }

    func chrome(for block: MountedBlock, slotTop: CGFloat, frame: NSRect, geometry: ColumnGeometry) -> [BlockChrome] {
        var result: [BlockChrome] = []
        var edge = geometry.leading
        var listDepth = 0
        for (depth, frameKind) in block.containers.frames.enumerated() {
            switch frameKind {
            case .quote:
                let barX = edge + (theme.pointsPerEm * EditorMetrics.quoteBarInset).rounded()
                let barTop = block.continues[depth] ? slotTop : frame.minY
                let width = max((theme.pointsPerEm * EditorMetrics.quoteBarWidth).rounded(), 2)
                result.append(.quoteBar(NSRect(x: barX, y: barTop, width: width, height: frame.maxY - barTop)))
                edge += (theme.pointsPerEm * EditorMetrics.quoteIndent).rounded()
            case .listItem(let item):
                edge += (theme.pointsPerEm * EditorMetrics.listIndent).rounded()
                if block.opens[depth] {
                    let trailing = edge - (theme.pointsPerEm * EditorMetrics.markerGap).rounded()
                    let baseline = frame.minY + block.view.firstBaseline
                    if let checked = item.task {
                        let box = checkboxRect(trailing: trailing, baseline: baseline)
                        result.append(.checkbox(box, checked: checked, leaf: block.leaf, depth: depth))
                    } else {
                        let number = item.marker.isOrdered ? displayNumber(of: item, atDepth: depth, leaf: block.leaf) : nil
                        result.append(.marker(Self.marker(for: item, depth: listDepth, number: number), trailing: trailing, baseline: baseline))
                    }
                }
                listDepth += 1
            }
        }
        return result
    }

    /// A task box ending at `trailing`, centered on the body text's x-height above `baseline`.
    private func checkboxRect(trailing: CGFloat, baseline: CGFloat) -> NSRect {
        let size = (theme.pointsPerEm * EditorMetrics.checkboxSize).rounded()
        let center = baseline - theme.bodyFont.xHeight / 2
        return NSRect(x: trailing - size, y: (center - size / 2).rounded(), width: size, height: size)
    }

    /// The marker an item shows: a bullet by depth, a task box's glyph, or an ordered item's `number` (what it shows,
    /// `displayNumber`), or the number written when that's unknown.
    nonisolated static func marker(for item: ListItemFrame, depth: Int, number: Int? = nil) -> String {
        if let task = item.task {
            return task ? "☑" : "☐"
        }
        switch item.marker {
        case .bullet:
            return ["•", "◦", "▪"][depth % 3]
        case let .ordered(_, written, delimiter):
            return "\(number ?? written)\(UnicodeScalar(delimiter))"
        }
    }
}
