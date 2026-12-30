import Foundation
import MarkneatKit

/// Keeping the open note's name while something under way goes by its path, which naming it after its first line would
/// leave gone.
extension WorkspaceWindowModel {
    /// Keeps the open note's name until `releaseNaming()`. Held from the asking, as a move waits its turn behind others.
    package func holdNaming() {
        naming.holds += 1
        // A pause under way waits for the hold's end instead: a move that opens the note anew would drop it.
        if let autoNameTimer, !autoNameTimer.isCancelled {
            autoNameTimer.cancel()
            naming.isHeldBack = true
        }
    }

    /// Whether the field of a rename in place is open on the open note or a folder holding it.
    var renamesOpenFile: Bool {
        renaming.map(holdsOpenFile) ?? false
    }

    /// Does `work` with the open note's name held, if it's one of `paths` or inside one: a long move of anything else
    /// leaves it to be named.
    func holdingNaming(of paths: [String], _ work: () async -> Void) async {
        guard paths.contains(where: holdsOpenFile) else {
            return await work()
        }
        holdNaming()
        defer { releaseNaming() }
        await work()
    }

    /// Ends a hold.
    package func releaseNaming() {
        naming.holds -= 1
        resumeNaming()
    }

    /// Names a note kept from it a pause later, once nothing goes by its path; any other is left alone, or it would lose
    /// the name an undo just gave back, which its redo goes by.
    func resumeNaming() {
        guard naming.holds == 0, !renamesOpenFile, naming.isHeldBack else {
            return
        }
        naming.isHeldBack = false
        // A question about it holds the name in turn, until it's put away (`cancelConfirmation()`).
        if isActive, !asksAboutOpenFile {
            documentTextChanged()
        }
    }

    /// Where the item at `path` is now, for a menu, whose items keep the path they were made with though the open note
    /// is named while it shows.
    package func followingNaming(_ path: String) -> String {
        guard let rename = naming.lastRename, rename.from == path, rename.to == openFile,
              let old = try? place(of: path), let new = try? place(of: rename.to),
              // The old name still finds the note when only its case changed.
              !FileNames.isTaken(old, excluding: new) else {
            return path
        }
        return rename.to
    }
}

struct OpenNoteNaming {
    /// How many things under way go by the open note's path (`WorkspaceWindowModel.holdNaming()`).
    var holds = 0
    /// Whether one, or a rename's field, kept the open note from being named, which its end does. Not by its session: a
    /// move may open it anew.
    var isHeldBack = false
    /// The last rename in the window, by the path before and after, for `followingNaming(_:)`.
    var lastRename: (from: String, to: String)?
}
