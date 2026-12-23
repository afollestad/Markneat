import Foundation

/// The numbers ordered list items get when saved.
///
/// Only lists an edit restructured (`MarkdownDocument.restructuredLists`) are renumbered: a list whose items all
/// repeat its start number keeps repeating it, and any other counts up from the list's start. Every other list keeps
/// its numbers as written, however odd.
struct ListNumbering {
    private var markers: [UInt64: (marker: ListMarker, indentChange: Int)] = [:]
    /// The last path renumbered, which an item's leaves share.
    private var last: (path: ContainerPath, renumbered: ContainerPath)?

    init(_ document: MarkdownDocument) {
        guard !document.restructuredLists.isEmpty else {
            return
        }
        var items: [UInt64: [(id: UInt64, marker: ListMarker)]] = [:]
        var seen: Set<UInt64> = []
        for leaf in document.leaves {
            for case .listItem(let item) in leaf.containers.frames where document.restructuredLists.contains(item.listID) {
                if seen.insert(item.itemID).inserted {
                    items[item.listID, default: []].append((item.itemID, item.marker))
                }
            }
        }
        for list in items.values {
            renumber(list)
        }
    }

    /// `path` with its ordered items renumbered, or `path` itself when none change.
    mutating func path(for path: ContainerPath) -> ContainerPath {
        guard !markers.isEmpty else {
            return path
        }
        if let last, last.path === path {
            return last.renumbered
        }
        var frames = path.frames
        var changes = false
        for index in path.frames.indices {
            guard case .listItem(var item) = path.frames[index], let update = markers[item.itemID] else {
                continue
            }
            item.marker = update.marker
            item.contentIndent = max(item.contentIndent + update.indentChange, ContainerPrefixes.width(of: update.marker) + 1)
            frames[index] = .listItem(item)
            changes = true
        }
        guard changes else {
            return path
        }
        let renumbered = ContainerPath(frames)
        last = (path, renumbered)
        return renumbered
    }

    private mutating func renumber(_ items: [(id: UInt64, marker: ListMarker)]) {
        let numbers = items.compactMap { item -> Int? in
            if case .ordered(_, let number, _) = item.marker {
                return number
            }
            return nil
        }
        guard case .ordered(let start, _, _) = items.first?.marker, numbers.count == items.count else {
            return
        }
        // A list repeating one number (`1.` on every item) keeps doing so; one repeating another than it starts at (its
        // first item deleted, or lists joined) would read as starting there.
        if numbers.count > 1, numbers.allSatisfy({ $0 == start }) {
            return
        }
        for (index, item) in items.enumerated() {
            guard case let .ordered(_, number, delimiter) = item.marker, number != start + index else {
                continue
            }
            let marker = ListMarker.ordered(start: start, number: start + index, delimiter: delimiter)
            markers[item.id] = (marker, ContainerPrefixes.width(of: marker) - ContainerPrefixes.width(of: item.marker))
        }
    }
}
