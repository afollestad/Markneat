import Foundation
import MarkneatKit

/// A platform window, as the router and sync bring it forward or close it.
@MainActor
package protocol AppWindow: AnyObject {
    func bringForward()
    func close()
}

/// A workspace window's model, as the services reach it without its editor.
@MainActor
package protocol WorkspaceWindowing: AnyObject {
    var workspace: WorkspaceRef { get }
    var owner: SessionOwner { get }
    var root: URL? { get }
    var openFile: String? { get }
    @discardableResult
    func carryOut(_ request: WindowRequest) -> Task<Void, Never>
    func fileReleased(at url: URL)
    func closeOpenFile(trashing path: String?) async
    func rootMoved()
    /// `workspace`, equal to the one shown, was just opened: takes its bookmark where the one kept may lead nowhere, and
    /// shows a root that was missing.
    func openedAgain(as workspace: WorkspaceRef)
    /// Shows a file opened alone (`WorkspaceRef.file`) from where it is now: its session follows it only where it has access.
    func followFileAlone()
    func refreshPinnedPaths()
    func suspendWatching()
    func resumeWatching()
    func dropTags()
    /// Forgets the tags kept of files changed since they were read, as some were found locked.
    func forgetChangedTags() async
    /// The notes at `urls` were locked, open or not: lets go of what their tags and the search showed of their text.
    func notesLocked(at urls: [URL])
    func cameBack(_ path: String, marks: ItemMarks) async
    func reloadFolders(of companions: [String], beside path: String) async
    /// Lands everything under way before the app quits: stops folder transfers and image imports, lets a move finish.
    func finishForQuit() async
    /// Keeps what's drawn on an open canvas (`SketchDrafts`).
    func keepSketch()
    /// Lands what's typed, after any move under way, while folder transfers and image imports go on.
    func finishForBackground() async
    /// Before the notes lock again: ends what a locked note has under way, the sketch being drawn landing in it. Waits for
    /// no move: the note stays in sight until this returns (`NotesLockService.gate()`).
    func finishForGate() async
}
