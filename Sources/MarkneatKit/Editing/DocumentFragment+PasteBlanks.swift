import Foundation

/// Blocks a paste leaves showing nothing at a container's start, which a file can't hold.
extension MarkdownDocument {
    /// Takes out the leaves in `range` that start their innermost container showing nothing while more of it follows
    /// (`startsBlank(at:)`): blocks pasted after a pasted item went into it, or the rest of the target item went with one
    /// pasted last. A file writes such an item's marker alone, the next block its first, and reads no block there. Each
    /// one's place is checked again, so the leaves after it that start the container blank go too. Returns the indices
    /// taken out, as they were before any went. It reads every leaf in `range`, so callers skip it when no pasted leaf
    /// may show nothing (`mayShowNothing`).
    mutating func dropBlankStarts(in range: Range<Int>) -> [Int] {
        var dropped: [Int] = []
        var index = range.lowerBound
        while index < range.upperBound - dropped.count, index + 1 < leaves.count {
            guard startsBlank(at: index) else {
                index += 1
                continue
            }
            removeLeaves(index..<(index + 1))
            dropped.append(index + dropped.count)
        }
        return dropped
    }

    /// Whether the leaf at `index` shows nothing before more of its innermost container: an empty container's leaf (an
    /// empty item, a bare `>`), or a paragraph writing nothing that starts the container (one writing nothing after
    /// more of it is the paragraph Return leaves, which stays).
    private func startsBlank(at index: Int) -> Bool {
        let leaf = leaves[index]
        let frames = leaf.containers.frames
        guard leaf.kind == .empty || leaf.kind == .paragraph, let innermost = frames.last else {
            return false
        }
        let next = leaves[index + 1].containers.frames
        guard next.count >= frames.count, next[frames.count - 1].id == innermost.id else {
            return false
        }
        let opens = index == 0 || !leaves[index - 1].containers.frames.contains { $0.id == innermost.id }
        return leaf.kind == .empty || opens && writesBlankLines(leaf)
    }
}
