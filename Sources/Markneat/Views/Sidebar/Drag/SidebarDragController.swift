import AppKit
import MarkneatKit
import Observation
import SwiftUI

/// The sidebar's drag, from a row's gesture passing its threshold to the drop, after Reqling's: rows stay put and the
/// dragged ones fade, a border shows the folder a drop goes into, and nothing changes until the mouse comes up. Option
/// held at the drop copies instead of moving. Escape cancels, a closed folder opens if the pointer rests on it, and the
/// list scrolls near its edges (`SidebarDragMonitorView`). Leaving the list hands it to AppKit (`handOff()`), so it
/// can drop in Finder or another window.
///
/// A row's gesture only starts the drag; from there the event monitor at the list's root drives it, since the row can
/// scroll out of the list mid-drag and take its gesture with it. Observed state is only what draws: `state`, which every
/// row reads and which changes as a drag starts and ends, and the candidate and visible frame the overlay reads. Row
/// frames change on every layout pass, so they stay unobserved.
@MainActor
@Observable
final class SidebarDragController {
    enum UpdateReason {
        case pointer
        /// Rows moved or the list scrolled under a still pointer. A `List` can publish a partial set of row frames
        /// before the full one, so a change of target from geometry waits `geometryGrace` before showing.
        case geometry
    }

    /// How long the pointer rests on a closed folder before it opens.
    static let springLoadDelay: Duration = .milliseconds(500)
    static let geometryGrace: Duration = .milliseconds(50)

    private(set) var state = SidebarDragState.idle
    private(set) var candidate: SidebarDropCandidate?
    /// The part of the list not under the search field or footer, in the window's coordinates (`SidebarDragGeometry`).
    private(set) var visibleFrame: CGRect?
    /// Where the list's top-left corner sits in the window, which the monitor's points and the overlay's drawing start
    /// from. Changes only as the list's layout does.
    private(set) var listOrigin = CGPoint.zero

    @ObservationIgnored let model: WorkspaceWindowModel
    @ObservationIgnored let system: SidebarDragSystem
    @ObservationIgnored let listHost = SidebarListHost()
    @ObservationIgnored var reducesMotion = false
    @ObservationIgnored private var frames: [String: CGRect] = [:]
    /// Where the monitor saw the pointer before the row's gesture started the drag, which it does on the same event.
    @ObservationIgnored private var pendingMonitorLocation: CGPoint?
    @ObservationIgnored var geometryMissToken: UUID?
    @ObservationIgnored private var springLoad: (target: String, task: Task<Void, Never>)?
    /// The move or copy the last drop started, or the save or listing reload a drag out did, which tests wait on.
    @ObservationIgnored var dropping: Task<Void, Never>?
    /// A drag AppKit runs over the list (from Finder, another window, or this list's own once it left), while it's over
    /// it.
    @ObservationIgnored var nativeDrag: SidebarNativeDrop?
    /// The hand-off holding the open note's naming (`WorkspaceWindowModel.holdsNaming`) until it ends.
    @ObservationIgnored private var namingHeldBy: UUID?

    /// `initialDrag` starts a drag at a pointer for a snapshot, which can't move a mouse.
    init(model: WorkspaceWindowModel, system: SidebarDragSystem, initialDrag: (source: String, pointer: CGPoint)? = nil) {
        self.model = model
        self.system = system
        if let initialDrag, canDrag(initialDrag.source) {
            state = .active(SidebarDragSession(source: initialDrag.source, location: initialDrag.pointer))
        }
    }

    var isIdle: Bool {
        state == .idle
    }

    /// The drag over the list now, its own or a native one, which a spring-loaded folder and a pause for geometry wait
    /// on.
    var dragID: UUID? {
        state.session?.id ?? nativeDrag?.id
    }

    var animation: Animation? {
        reducesMotion ? nil : .easeInOut(duration: 0.16)
    }

    /// Whether `path`'s row fades: the dragged item, or inside it, there or handed off.
    func isDragged(_ path: String) -> Bool {
        if case .handedOff(let session) = state {
            return session.isDragged(path)
        }
        return state.session?.isDragged(path) ?? false
    }

    /// Whether a drag AppKit runs may drop on the list: not while the list's own is under way over it, but once that
    /// left, so it can come back.
    var takesNativeDrags: Bool {
        if case .handedOff = state {
            return true
        }
        return isIdle
    }

    /// Whether `path`'s gesture may start or continue a drag; only the dragged row's may while one is under way, and none
    /// while it's cancelled or handed off.
    func isSourceEnabled(_ path: String) -> Bool {
        switch state {
        case .idle: true
        case .active(let session): session.source == path
        case .cancelledUntilMouseUp, .handedOff: false
        }
    }

    /// A row's click: selects it, and gives the list's table the keyboard, as the table's own click did. Rows take the
    /// click themselves (`sidebarRowClick`), and Control-click is the context menu's.
    func click(_ path: String) {
        guard isIdle, !NSEvent.modifierFlags.contains(.control) else {
            return
        }
        model.select(path)
        listHost.focusTable()
    }

    /// The sidebar's rows now.
    func layout() -> SidebarDragLayout {
        SidebarDragLayout.make(children: model.children(of:), isExpanded: model.isExpanded)
    }

    /// Whether `path` can be dragged: not while a row is being renamed, and only a row the sidebar shows.
    private func canDrag(_ path: String) -> Bool {
        model.renaming == nil && model.searchQuery.isEmpty && layout().row(path) != nil
    }

    // MARK: - The row's gesture

    func sourceChanged(_ path: String) {
        guard isIdle, canDrag(path) else {
            return
        }
        let session = SidebarDragSession(source: path)
        withAnimation(animation) {
            state = .active(session)
        }
        if let pending = pendingMonitorLocation {
            pendingMonitorLocation = nil
            session.location = global(pending)
            updateCandidate(reason: .pointer)
        }
    }

    /// `travel` is how far the pointer went from the press. A drag that never showed a target and never strayed
    /// beyond a click's slop, not just ended within it, was a click with a shaky hand, and selects the row as one would.
    func sourceEnded(_ path: String, travel: CGSize = .zero) {
        switch state {
        case .active(let session) where session.source == path:
            let isClick = candidate == nil && session.frozenCandidate == nil && session.furthest < SidebarRowClick.slop
                && abs(travel.width) < SidebarRowClick.slop && abs(travel.height) < SidebarRowClick.slop
            finish(session.id)
            if isClick {
                click(path)
            }
        case .cancelledUntilMouseUp:
            clear()
        case .active, .idle, .handedOff:
            break
        }
    }

    // MARK: - The event monitor

    /// `location` is in the list's own coordinates, as the monitor sees it.
    func monitorMoved(to location: CGPoint) {
        switch state {
        case .idle:
            pendingMonitorLocation = location
        case .active(let session):
            let point = global(location)
            if let last = session.location, abs(last.x - point.x) <= 0.5, abs(last.y - point.y) <= 0.5 {
                return
            }
            session.location = point
            updateCandidate(reason: .pointer)
        case .cancelledUntilMouseUp, .handedOff:
            break
        }
    }

    /// `copying` is whether Option was down with the release, as the event reports it.
    func monitorMouseUp(at location: CGPoint, copying: Bool = false) {
        switch state {
        case .active(let session):
            session.location = global(location)
            updateCandidate(reason: .pointer)
            session.freeze(candidate, copying: copying)
            // The row's gesture usually ends the drag first; this ends one whose row scrolled away with its gesture.
            let id = session.id
            Task { @MainActor in self.finish(id) }
        case .cancelledUntilMouseUp(let id):
            Task { @MainActor in
                if case .cancelledUntilMouseUp(id) = self.state {
                    self.clear()
                }
            }
        case .handedOff(let session):
            // AppKit's session ends it (`handOffEnded`); a release seen here is one no session took.
            Task { @MainActor in
                self.endHandOff(session.id)
                self.releaseNaming(session.id)
            }
        case .idle:
            pendingMonitorLocation = nil
        }
    }

    /// Cancels the drag but keeps the latch until the mouse comes up.
    func escape() {
        guard case .active(let session) = state else {
            return
        }
        cancelSpringLoad()
        geometryMissToken = nil
        pendingMonitorLocation = nil
        withAnimation(animation) {
            candidate = nil
            state = .cancelledUntilMouseUp(session.id)
        }
    }

    /// Drops the drag outright: the pointer came up unseen, the window lost focus, or the list went away, began a
    /// rename, or started searching.
    func teardown() {
        guard !isIdle || candidate != nil || pendingMonitorLocation != nil || nativeDrag != nil else {
            return
        }
        clear()
    }

    func autoscrolled() {
        updateCandidate(reason: .geometry)
    }

    // MARK: - Geometry

    /// Takes one publication of the list's geometry, as every layout pass sends; nothing observed changes unless the
    /// list resized or the drop target did.
    func geometryChanged(_ geometry: SidebarDragGeometry) {
        frames = geometry.rows
        if let origin = geometry.list?.origin, origin != listOrigin {
            listOrigin = origin
        }
        if geometry.visible != visibleFrame {
            visibleFrame = geometry.visible
        }
        guard dragID != nil else {
            return
        }
        updateCandidate(reason: .geometry)
    }

    /// `location`, in the monitor's coordinates, which start at the list's top-left corner, in the window's.
    func global(_ location: CGPoint) -> CGPoint {
        CGPoint(x: location.x + listOrigin.x, y: location.y + listOrigin.y)
    }

    func updateCandidate(reason: UpdateReason) {
        guard let over = overTheList(), let visible = visibleFrame else {
            geometryMissToken = nil
            setCandidate(nil)
            return
        }
        let layout = layout()
        if let session = state.session, layout.row(session.source) == nil {
            // The dragged item went: deleted or moved from outside.
            clear()
            return
        }
        let next = sidebarDropCandidate(
            at: over.location, dragged: over.dragged, fromElsewhere: over.fromElsewhere, layout: layout, frames: frames, visible: visible
        )
        if reason == .geometry, let current = candidate, next?.target != current.target {
            scheduleGeometryMiss(for: over.id)
            return
        }
        geometryMissToken = nil
        setCandidate(next)
    }

    /// The drag over the list, where the pointer is, and what it holds. `nil` without one, or for a native drag of
    /// nothing that can go here.
    private func overTheList() -> DragOverList? {
        if let session = state.session, let location = session.location {
            return DragOverList(id: session.id, location: location, dragged: [session.source], fromElsewhere: false)
        }
        guard let native = nativeDrag, let location = native.location, let items = native.items else {
            return nil
        }
        let dragged = items.compactMap { item -> String? in
            if case .here(let path) = item {
                return path
            }
            return nil
        }
        return DragOverList(id: native.id, location: location, dragged: dragged, fromElsewhere: dragged.count < items.count)
    }

    func setCandidate(_ next: SidebarDropCandidate?) {
        guard next != candidate else {
            return
        }
        // A border moving from folder to folder jumps; one appearing or going fades.
        if next != nil, candidate != nil {
            candidate = next
        } else {
            withAnimation(animation) {
                candidate = next
            }
        }
        updateSpringLoad()
    }

    /// Waits out one grace period, never extended, for the full set of frames to confirm a target change.
    private func scheduleGeometryMiss(for sessionID: UUID) {
        guard geometryMissToken == nil else {
            return
        }
        let token = UUID()
        geometryMissToken = token
        let sleep = system.sleep
        Task { @MainActor [weak self] in
            try? await sleep(Self.geometryGrace)
            guard let self, self.geometryMissToken == token, self.dragID == sessionID else {
                return
            }
            self.geometryMissToken = nil
            self.updateCandidate(reason: .pointer)
        }
    }

    // MARK: - Opening a closed folder

    private func updateSpringLoad() {
        let target = candidate.flatMap { $0.opensAfterPause ? $0.target : nil }
        guard springLoad?.target != target else {
            return
        }
        cancelSpringLoad()
        guard let target, let sessionID = dragID else {
            return
        }
        let sleep = system.sleep
        let task = Task { @MainActor [weak self] in
            guard (try? await sleep(Self.springLoadDelay)) != nil, !Task.isCancelled else {
                return
            }
            self?.springOpen(target, sessionID: sessionID)
        }
        springLoad = (target, task)
    }

    private func springOpen(_ folder: String, sessionID: UUID) {
        springLoad = nil
        guard dragID == sessionID, candidate?.target == folder else {
            return
        }
        withAnimation(animation) {
            model.setExpanded(true, folder: folder)
        }
    }

    private func cancelSpringLoad() {
        springLoad?.task.cancel()
        springLoad = nil
    }

    // MARK: - Leaving the list

    /// Hands the list's drag to AppKit as the pointer leaves the list, so it can drop in Finder, another app, or another
    /// window's sidebar: what it carries, which `SidebarDragMonitorView` begins AppKit's session with; `nil` without one
    /// under way. What's typed in an open note it holds is saved, as the file goes as it is on disk, and the note isn't
    /// named after its first line until the drag ends, which would leave it carrying a path that's gone.
    func handOff() -> SidebarHandOff? {
        guard case .active(let session) = state, let root = model.root else {
            return nil
        }
        if model.openFile.map(session.isDragged) == true {
            model.holdsNaming = true
            namingHeldBy = session.id
        }
        cancelSpringLoad()
        geometryMissToken = nil
        pendingMonitorLocation = nil
        withAnimation(animation) {
            candidate = nil
            state = .handedOff(session)
        }
        let url = WorkspacePaths.url(of: session.source, in: root)
        let model = model
        dropping = Task { await model.saveOpenNotes(within: [url]) }
        return SidebarHandOff(
            id: session.id,
            url: url,
            item: SidebarDraggedItem(launch: SidebarDraggedItem.thisLaunch, workspace: model.workspace, path: session.source)
        )
    }

    /// AppKit's session for `handOff` ended with `operation`, the rows free again whatever it did: no row's drag can
    /// start until a new press, as theirs stayed off. A move that already took the item from its place (Finder's) shows
    /// now rather than once the folder watcher tells it, which forgets what this Mac remembered of it, sparing the open
    /// note, whose session carries it; one a sidebar took moves it afterwards, and shows it itself, where a listing read
    /// now could put it back.
    func handOffEnded(_ handOff: SidebarHandOff, operation: NSDragOperation) {
        endHandOff(handOff.id)
        releaseNaming(handOff.id)
        guard !operation.isDisjoint(with: [.move, .generic, .delete]),
              (try? FileManager.default.attributesOfItem(atPath: handOff.url.path)) == nil else {
            return
        }
        let model = model
        dropping = Task { await model.load(WorkspacePaths.parent(of: handOff.item.path)) }
    }

    /// Lets the open note be named after its first line again once the hand-off holding it ends, after the usual pause
    /// (`documentTextChanged()`, which checks it's still open here and named so); not as the window loses focus mid-drag
    /// (`teardown()`), while AppKit's session still carries its path.
    private func releaseNaming(_ id: UUID) {
        guard namingHeldBy == id else {
            return
        }
        namingHeldBy = nil
        model.holdsNaming = false
        model.documentTextChanged()
    }

    /// Back to idle, leaving a native drag over the list (the handed-off one, come back) to drop.
    private func endHandOff(_ id: UUID) {
        guard case .handedOff(let session) = state, session.id == id else {
            return
        }
        withAnimation(animation) {
            state = .idle
        }
    }

    // MARK: - Ending

    private func finish(_ sessionID: UUID) {
        guard case .active(let session) = state, session.id == sessionID else {
            return
        }
        session.freeze(candidate, copying: system.isOptionPressed())
        clear()
        // A sidebar hidden mid-drag (⌃⌘S) took its rows away; the border it last showed is no place to drop.
        guard model.columnVisibility != .detailOnly, let target = session.frozenCandidate?.target else {
            return
        }
        // The table takes the keyboard, as a click on a row gives it, so Edit ▸ Undo reaches the move just made.
        listHost.focusTable()
        let model = model
        dropping = Task { await model.transfer(session.source, into: target, copying: session.copies) }
    }

    private func clear() {
        cancelSpringLoad()
        geometryMissToken = nil
        pendingMonitorLocation = nil
        nativeDrag = nil
        withAnimation(animation) {
            if state != .idle {
                state = .idle
            }
            if candidate != nil {
                candidate = nil
            }
        }
    }
}

/// The list's drag as AppKit runs it once it left the list (`SidebarDragController.handOff()`): the item's file, and the
/// item as a sidebar of this run reads it back.
struct SidebarHandOff: Equatable {
    let id: UUID
    let url: URL
    let item: SidebarDraggedItem
}

/// A drag over the list, as its drop is worked out: where the pointer is, in the window's coordinates, this workspace's
/// items it holds, and whether any come from elsewhere.
private struct DragOverList {
    let id: UUID
    let location: CGPoint
    let dragged: [String]
    let fromElsewhere: Bool
}
