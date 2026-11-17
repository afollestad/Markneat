import Foundation

/// The save check's reach past its windows: a file opens each container and list once, so a model that opens one again,
/// however far from where it closed, never reads back.
extension Writer {
    /// Whether an edit did more to `leaf` than type in it: put it in place, or moved it or its lines into other
    /// containers. Only such a leaf's containers and lists can be opened again by a leaf far from where they closed
    /// (`watchContainers(of:)`); one changed beside them opens them again right there, which the check of its own window
    /// sees. Text typed in place, in the containers the file wrote it in (`EditedBody.writtenIn`), keeps the file's, as
    /// does a leaf whose separator alone changed (a neighbor deleted or merged into it: taking leaves out parts no
    /// container), so saves after typing in or deleting from a long list skip the walk.
    static func changedBeyondTyping(_ leaf: Leaf) -> Bool {
        switch leaf.body {
        case .source:
            return false
        case .edited(let edited):
            return edited.writtenIn !== leaf.containers
        case .moved:
            return true
        }
    }

    /// Watches the containers and lists of `leaf`, which an edit changed beyond typing (`changedBeyondTyping`). A leaf
    /// still after the leaf it followed in the file (`followsAsRead`), in the very containers it was written in (only
    /// their lists relabeled or respaced, as splitting or joining a list does to every item after the edit), stays where
    /// they hold it, so only its lists are watched: the walk then checks few, however long the list.
    mutating func watchContainers(of leaf: Leaf) {
        let frames = leaf.containers.frames
        if followsAsRead(leaf), let old = Self.writtenContainers(of: leaf)?.frames, old.lazy.map(\.id).elementsEqual(frames.lazy.map(\.id)) {
            for case .listItem(let item) in frames {
                watched.insert(item.listID)
            }
            return
        }
        for frame in frames {
            watched.insert(frame.id)
            if let item = frame.listItem {
                watched.insert(item.listID)
            }
        }
    }

    /// Whether `leaf` still follows the leaf it did in the file. A move gives each leaf it moves a separator picked
    /// afresh, so one with its separator as read does. One whose separator is picked afresh otherwise (as relabeling a
    /// tight list's items does with their empty ones) does when its lines start where those of the leaf written before
    /// it ended (`sourceEnd`).
    private func followsAsRead(_ leaf: Leaf) -> Bool {
        if case .source = leaf.trivia {
            return true
        }
        guard let start = Self.sourceLines(of: leaf)?.lowerBound, let sourceEnd else {
            return false
        }
        return start == sourceEnd
    }

    /// Where `leaf`'s lines sit in the file, when they're from it.
    static func sourceLines(of leaf: Leaf) -> Range<Int>? {
        switch leaf.body {
        case .source(let range), .moved(let range, _):
            range
        case .edited:
            nil
        }
    }

    /// The containers the file wrote `leaf`'s lines in, when it's from the file.
    private static func writtenContainers(of leaf: Leaf) -> ContainerPath? {
        switch leaf.body {
        case .source:
            leaf.containers
        case .moved(_, let prefixedFor):
            prefixedFor
        case .edited(let edited):
            edited.writtenIn
        }
    }

    /// Whether a leaf written opens again a watched container or list that the leaves before it closed, however far
    /// from where it closed. Checked once everything is written, and only when an edit did more than type in leaves
    /// (`changedBeyondTyping`): it runs through every leaf of the file (about 2 ms for 100,000 list items), past those
    /// writing blank lines alone, as `previousText` does.
    func reopensContainer() -> Bool {
        guard !watched.isEmpty else {
            return false
        }
        var tracker = ReopenTracker(watched)
        var before: ContainerPath?
        var blanks = blankLeaves.makeIterator()
        var blank = blanks.next()
        for index in leaves.indices {
            guard index != blank else {
                blank = blanks.next()
                continue
            }
            let containers = leaves[index].containers
            if tracker.reopens(containers, after: before) {
                return true
            }
            before = containers
        }
        return false
    }
}

/// The watched containers and lists closed so far, sorted: a binary search over the few an edit changed costs less
/// than hashing, for every item of a long list.
struct ReopenTracker {
    let watched: [UInt64]
    var closed: [Bool]

    init(_ watched: Set<UInt64>) {
        self.watched = watched.sorted()
        closed = Array(repeating: false, count: watched.count)
    }

    /// Notes the containers and lists that close between leaves written in `before` and `containers`, and returns
    /// whether `containers` opens one closed already.
    mutating func reopens(_ containers: ContainerPath, after before: ContainerPath?) -> Bool {
        // Leaves of one container share its path: nothing closes or opens between them.
        guard before !== containers else {
            return false
        }
        let (old, new) = (before?.frames ?? [], containers.frames)
        let shared = ContainerPrefixes.sharedDepth(before ?? .root, containers)
        for depth in shared..<old.count {
            close(old[depth].id)
            // A list goes on past its item closing at the depth both share, into another of its items.
            if let list = old[depth].listItem?.listID, depth > shared || depth >= new.count || new[depth].listItem?.listID != list {
                close(list)
            }
        }
        for depth in shared..<new.count {
            if isClosed(new[depth].id) {
                return true
            }
            // (One going on past an item at the depth both share isn't closed: the leaf before would have opened it again.)
            if let list = new[depth].listItem?.listID, isClosed(list) {
                return true
            }
        }
        return false
    }

    private mutating func close(_ id: UInt64) {
        if let index = index(of: id) {
            closed[index] = true
        }
    }

    private func isClosed(_ id: UInt64) -> Bool {
        index(of: id).map { closed[$0] } ?? false
    }

    private func index(of id: UInt64) -> Int? {
        var (low, high) = (0, watched.count)
        while low < high {
            let middle = (low + high) / 2
            if watched[middle] < id {
                low = middle + 1
            } else {
                high = middle
            }
        }
        return low < watched.count && watched[low] == id ? low : nil
    }
}
