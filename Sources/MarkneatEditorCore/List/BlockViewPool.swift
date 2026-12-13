/// A pooled block view (`BlockViewPool`): each app's TextKit 1 view of a block.
package protocol PooledBlockView: AnyObject {
    associatedtype Host: PooledBlockHost where Host.Block == Self
    init()
    /// The sideways host it lives in, for a block whose lines don't wrap; `nil` for any other.
    var host: Host? { get }
    var isHidden: Bool { get set }
    /// Lets go of the block it showed, and what was drawn of it.
    func clear()
    func removeFromSuperview()
}

/// A sideways host a pooled block view lives in, the two pooled together.
package protocol PooledBlockHost: AnyObject {
    associatedtype Block: PooledBlockView
    init()
    var textView: Block { get }
    var isHidden: Bool { get set }
    /// Readies it for the code block it shows next, as a table's row may have changed it.
    func prepareForNextBlock()
    func removeFromSuperview()
}

/// Spare block views, so scrolling reuses the few a screen holds instead of making one per block. Code blocks' views come
/// with their hosts, kept apart.
package final class BlockViewPool<Block: PooledBlockView> {
    /// Enough for the churn of a fast scroll; the views on screen stay mounted, not spare. Beyond it, the oldest spare
    /// is let go.
    package static var capacity: Int { 60 }
    /// Code blocks and table rows, whose hosts are fewer: enough for a screenful of a table's rows.
    package static var hostCapacity: Int { 60 }

    private var spare: [Block] = []
    private var spareHosts: [Block.Host] = []

    package var spareCount: Int { spare.count + spareHosts.count }

    package init() {}

    /// A spare view, or a new one: in a host, for a block whose lines don't wrap (`hosted`).
    package func dequeue(hosted: Bool = false) -> Block {
        if hosted {
            return dequeueHost().textView
        }
        if let view = spare.popLast() {
            view.isHidden = false
            return view
        }
        return Block()
    }

    /// A spare host, or a new one, with its text view.
    package func dequeueHost() -> Block.Host {
        let host = spareHosts.popLast() ?? Block.Host()
        host.isHidden = false
        host.prepareForNextBlock()
        return host
    }

    /// Keeps `view` as a spare. A full pool lets its oldest spare go, out of the window on the next turn of the main
    /// actor: a view pooled in this event can be the one the system is still handling a key in (Return splitting its
    /// block, then scrolling far enough to pool a screenful more), which mustn't be freed mid-event.
    package func enqueue(_ view: Block) {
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
