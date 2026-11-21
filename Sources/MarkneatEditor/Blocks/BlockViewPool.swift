import AppKit

/// Spare block views, so scrolling reuses the few a screen holds instead of making one per block. Code blocks' views come
/// with their hosts (`CodeBlockHost`), kept apart.
final class BlockViewPool {
    /// Enough for the churn of a fast scroll; the views on screen stay mounted, not spare. Beyond it, the oldest spare
    /// is let go.
    static let capacity = 60
    /// Code blocks and table rows, whose hosts are fewer: enough for a screenful of a table's rows.
    static let hostCapacity = 60

    private var spare: [TextBlockView] = []
    private var spareHosts: [CodeBlockHost] = []

    var spareCount: Int { spare.count + spareHosts.count }

    /// A spare view, or a new one: in a host, for a block whose lines don't wrap (`hosted`).
    func dequeue(hosted: Bool = false) -> TextBlockView {
        if hosted {
            return dequeueHost().textView
        }
        if let view = spare.popLast() {
            view.isHidden = false
            return view
        }
        return TextBlockView()
    }

    /// A spare host, or a new one, with its text view.
    func dequeueHost() -> CodeBlockHost {
        let host = spareHosts.popLast() ?? CodeBlockHost()
        host.isHidden = false
        // A table's rows but its last show no scroller (`BlockListView.markLastTableRow`); code always does.
        host.hasHorizontalScroller = true
        return host
    }

    /// Keeps `view` as a spare. A full pool lets its oldest spare go, out of the window on the next turn of the main
    /// actor: a view pooled in this event can be the one AppKit is still handling a key in (Return splitting its
    /// block, then scrolling far enough to pool a screenful more), which mustn't be freed mid-event.
    func enqueue(_ view: TextBlockView) {
        if let host = view.host {
            host.isHidden = true
            view.clear()
            spareHosts.append(host)
            if spareHosts.count > Self.hostCapacity {
                let evicted = spareHosts.removeFirst()
                Task { @MainActor in
                    evicted.removeFromSuperview()
                }
            }
            return
        }
        view.isHidden = true
        view.clear()
        spare.append(view)
        if spare.count > Self.capacity {
            let evicted = spare.removeFirst()
            Task { @MainActor in
                evicted.removeFromSuperview()
            }
        }
    }
}
