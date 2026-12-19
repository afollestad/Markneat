import AppKit
import MarkneatKit

/// The sidebar's rows as a drag sees them, in the order they show. Rebuilt for every targeting pass, since a folder
/// opened mid-drag adds rows.
struct SidebarDragLayout: Equatable {
    struct Row: Equatable {
        let path: String
        let isFolder: Bool
        /// A closed folder that can open, which opens if the pointer rests on it.
        let opensAfterPause: Bool
        /// A folder that leads back to one above it; nothing goes into it.
        let isCycle: Bool
        /// A note in the Pinned section, apart from its folder: a drop on it would go somewhere the pointer isn't.
        var isPinned = false
    }

    let rows: [Row]

    /// The pinned notes, then the workspace's rows as `children` lists them, each open folder followed by its own.
    static func make(pinned: [FileTreeNode], children: (String) -> [FileTreeNode], isExpanded: (String) -> Bool) -> SidebarDragLayout {
        var rows = pinned.map { Row(path: $0.relativePath, isFolder: false, opensAfterPause: false, isCycle: false, isPinned: true) }
        func add(_ folder: String) {
            for node in children(folder) {
                let isFolder = node.kind == .folder
                let isOpen = node.isExpandable && isExpanded(node.relativePath)
                rows.append(Row(path: node.relativePath, isFolder: isFolder, opensAfterPause: node.isExpandable && !isOpen, isCycle: node.isCycle))
                if isOpen {
                    add(node.relativePath)
                }
            }
        }
        add("")
        return SidebarDragLayout(rows: rows)
    }

    func row(_ path: String) -> Row? {
        rows.first { $0.path == path }
    }
}

/// What a drop does once the drag ends: puts the dragged item in a folder, `""` for the workspace's top level.
typealias SidebarDropTarget = String

/// A drop target and what shows it: a border around the folder it goes into, with its open contents. All geometry is in
/// the sidebar's drag coordinate space (`SidebarDragGeometry`).
struct SidebarDropCandidate: Equatable {
    let target: SidebarDropTarget
    /// The span the border wraps: the folder's row and its open contents, or the whole list for the top level.
    let border: CGRect
    /// A closed folder, which opens if the pointer rests on it (`SidebarDragController`).
    var opensAfterPause = false
}

/// The drop under `point` for a drag of `dragged`, this workspace's items, and `fromElsewhere` items from anywhere else,
/// or `nil` where a drop would do nothing.
///
/// Each mounted row owns a band reaching halfway to the rows either side of it, so the gaps between rows still hit one;
/// past the last row is the top level. A folder's row drops into it; a file's, into the folder it's in; a pinned note's,
/// or anywhere outside a tree beside them (the section headers, a collapsed section), nowhere.
/// Nothing goes into a dragged item, anything inside one, a folder that leads back up the tree, or the folder every
/// item is already in.
func sidebarDropCandidate(
    at point: CGPoint,
    dragged: [String],
    fromElsewhere: Bool = false,
    layout: SidebarDragLayout,
    frames: [String: CGRect],
    visible: CGRect
) -> SidebarDropCandidate? {
    guard visible.contains(point) else {
        return nil
    }
    let mounted = layout.rows.compactMap { row in frames[row.path].map { (row, $0) } }.sorted { $0.1.minY < $1.1.minY }
    if layout.rows.first?.isPinned == true, let tree = layout.rows.first(where: { !$0.isPinned }) {
        // Above the tree's first row, or, with it unmounted under mounted pins, anywhere: its section is collapsed, or
        // it's below the visible edge.
        let outside = frames[tree.path].map { point.y < $0.minY } ?? mounted.allSatisfy(\.0.isPinned)
        if outside {
            return nil
        }
    }
    var hit: SidebarDragLayout.Row?
    for (index, (row, frame)) in mounted.enumerated() {
        let previous = index > 0 && !mounted[index - 1].0.isPinned ? mounted[index - 1] : nil
        let above = index > 0 ? (mounted[index - 1].1.maxY + frame.minY) / 2 : -CGFloat.infinity
        let gap = previous.map { frame.minY - $0.1.maxY } ?? 0
        let below = index < mounted.count - 1 ? (frame.maxY + mounted[index + 1].1.minY) / 2 : frame.maxY + max(gap, 0) / 2
        if point.y >= above, point.y < below {
            hit = row
            break
        }
    }
    guard hit?.isPinned != true else {
        return nil
    }
    let target = hit.map { $0.isFolder ? $0.path : WorkspacePaths.parent(of: $0.path) } ?? ""
    let isDragged = dragged.contains { target == $0 || target.hasPrefix($0 + "/") }
    let staysPut = !fromElsewhere && !dragged.isEmpty && dragged.allSatisfy { WorkspacePaths.parent(of: $0) == target }
    guard !isDragged, !staysPut, layout.row(target)?.isCycle != true else {
        return nil
    }
    guard !target.isEmpty else {
        return SidebarDropCandidate(target: target, border: visible)
    }
    // The folder's row, and the last row inside it, wherever they are; one scrolled out of view reaches the list's edge.
    let contents = layout.rows.filter { !$0.isPinned && ($0.path == target || $0.path.hasPrefix(target + "/")) }
    let top = frames[target]?.minY ?? visible.minY
    let bottom = contents.last.flatMap { frames[$0.path]?.maxY } ?? visible.maxY
    return SidebarDropCandidate(
        target: target,
        border: CGRect(x: visible.minX, y: top, width: visible.width, height: max(bottom - top, 0)),
        opensAfterPause: hit?.path == target && hit?.opensAfterPause == true
    )
}

/// What a drop of items from `allowed`'s source does, by Finder's rules: a move on the same volume, a copy onto another.
/// The source's mask carries the keys held, as Finder's own drags' does: Option narrows it to a copy, Command to a move
/// (`.generic`, which is answered as is, AppKit taking only an operation the mask holds), whichever volume. A source
/// offering a copy and `.generic` but no move copies. Anything else, such as a link (Control), does nothing.
func sidebarDropOperation(allowed: NSDragOperation, sameVolume: Bool) -> NSDragOperation {
    let canMove = allowed.contains(.move) || allowed.contains(.generic) && !allowed.contains(.copy)
    let canCopy = allowed.contains(.copy)
    if canMove, sameVolume || !canCopy {
        return allowed.contains(.move) ? .move : .generic
    }
    return canCopy ? .copy : []
}
