import AppKit
import MarkneatKit
import MarkneatUI

/// Drags AppKit runs over the list rather than the list's own: files from Finder or another app, and items dragged
/// from another window's sidebar, or out of this one's list and back. The monitor's view takes them
/// (`SidebarDragMonitor+Drops.swift`), and they show their target, open folders, and scroll the list as the list's own
/// drag does; the drop goes to `WorkspaceWindowModel.drop(_:into:copying:)`.
extension SidebarDragController {
    /// Where a native drag over the list would drop as it moves, or rests (AppKit asks again), and what it would do
    /// there: nothing while the list's own drag is under way over it, the sidebar or the folders aren't showing, or a row is
    /// being renamed, as for the list's own drag: the drop would end the rename, which goes first, away from the folder
    /// shown.
    func nativeDragMoved(_ drag: SidebarNativeDrag) -> NSDragOperation {
        guard takesNativeDrags, model.columnVisibility != .detailOnly, model.showsTree, model.renaming == nil else {
            nativeDragEnded()
            return []
        }
        if nativeDrag?.sequence != drag.sequence {
            nativeDragEnded()
            nativeDrag = SidebarNativeDrop(sequence: drag.sequence, items: model.droppedItems(drag.payload()))
        }
        guard let native = nativeDrag else {
            return []
        }
        // Keys that leave nothing it can do (Control's link) show no target, until they're let go.
        guard !drag.allowed.isDisjoint(with: [.copy, .move, .generic]) else {
            native.location = nil
            geometryMissToken = nil
            setCandidate(nil)
            return []
        }
        let point = global(drag.location)
        if native.location != point {
            native.location = point
            updateCandidate(reason: .pointer)
        }
        return operation(of: native, allowed: drag.allowed)
    }

    /// Drops what a native drag brings where it shows a target; whether anything goes.
    func nativeDragDropped(_ drag: SidebarNativeDrag) -> Bool {
        let operation = nativeDragMoved(drag)
        let target = candidate?.target
        let items = nativeDrag?.items
        nativeDragEnded()
        guard operation != [], let target, let items else {
            return false
        }
        // The table takes the keyboard, as for the list's own drop, so Edit ▸ Undo reaches it once the window does.
        listHost.focusTable()
        let model = model
        dropping = Task { await model.drop(items, into: target, copying: operation == .copy) }
        return true
    }

    /// Whether a native drag over the list scrolls it near its edges: one with something that can go here, and keys
    /// that let it.
    var nativeDragScrolls: Bool {
        nativeDrag?.items != nil && nativeDrag?.location != nil
    }

    /// The native drag left the list, ended elsewhere, or dropped.
    func nativeDragEnded() {
        guard nativeDrag != nil else {
            return
        }
        nativeDrag = nil
        geometryMissToken = nil
        setCandidate(nil)
    }

    /// What `native` does over the folder it shows (`sidebarDropOperation`), its first item's volume against the folder's
    /// read once per folder: where the folder leads, as one linked in from another volume puts what it takes there. The
    /// item's own, as a link moves as the link.
    private func operation(of native: SidebarNativeDrop, allowed: NSDragOperation) -> NSDragOperation {
        guard let target = candidate?.target, let first = native.items?.first, let root = model.root else {
            return []
        }
        let sameVolume = native.sameVolume[target] ?? {
            let folder = WorkspacePaths.url(of: target, in: root).resolvingSymlinksInPath()
            let same = model.url(of: first).map { WorkspaceWindowModel.areOnOneVolume($0, folder) } ?? false
            native.sameVolume[target] = same
            return same
        }()
        return sidebarDropOperation(allowed: allowed, sameVolume: sameVolume)
    }
}

/// A drag AppKit runs over the list, as its destination view reads it (`SidebarDragMonitor+Drops.swift`).
struct SidebarNativeDrag {
    /// AppKit's number for the drag, the same from entering the list to the drop.
    let sequence: Int
    /// What it carries, read only as it enters the list: AppKit asks where it drops many times a second.
    let payload: @MainActor () -> SidebarDropPayload
    /// The pointer, in the monitor's coordinates.
    let location: CGPoint
    /// What its source allows, as the keys held narrow it.
    let allowed: NSDragOperation
}

/// A native drag while it's over the list.
@MainActor
final class SidebarNativeDrop {
    let id = UUID()
    let sequence: Int
    /// What it holds, by the window that moves each; `nil` when nothing of it can go here.
    let items: [DroppedItem]?
    /// In the window's coordinates; `nil` while the keys held leave nothing it can do.
    var location: CGPoint?
    /// Whether its first item is on each folder's volume, by the folder's path.
    var sameVolume: [String: Bool] = [:]

    init(sequence: Int, items: [DroppedItem]?) {
        self.sequence = sequence
        self.items = items
    }
}
