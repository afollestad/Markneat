import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// What the app asks of the system beyond its own files: the file browser, pickers, links, sharing, and alerts. Tests
/// inject a fake, so nothing reaches the real ones.
@MainActor
package protocol AppSystem: AnyObject {
    func reveal(_ urls: [URL])
    func openExternally(_ url: URL)
    /// The system's iCloud settings, where the person signs in or turns on iCloud Drive.
    func openICloudSettings()
    /// The files and folders the person picks in an Open panel, or none when they cancel.
    func chooseItemsToOpen() async -> [URL]
    /// The image files the person picks to insert, or none when they cancel.
    func chooseImages() async -> [URL]
    /// The folder the person picks to import into a new iCloud workspace, or `nil` when they cancel; reading it takes
    /// its security-scoped access.
    func chooseFolderToImport(in window: PlatformWindow?) async -> URL?
    /// Exports the workspace `name` into a folder wherever the person picks, which `write` is given to write its copy in,
    /// saying whether it did: the Mac asks where first, iOS once it's written.
    func exportFolder(of name: String, in window: PlatformWindow?, write: (URL) async -> Bool) async
    /// Exports a file of `type`, which `write` writes at the URL it's given, named `suggestedName` or what the person
    /// renames it to, as `exportFolder` does.
    func exportFile(suggestedName: String, type: UTType, in window: PlatformWindow?, write: (URL) async -> Bool) async
    /// Asks what to do with edits to `fileName` that couldn't be saved as its window closed: `true` does what
    /// `situation` allows to save them (try again, keep this version, restore the file), `false` discards them.
    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool
    /// Asks whether a deletion made here may stop sharing: `true` stops it, `false` brings back what it deleted.
    func askToStopSharing(_ message: String, detail: String) async -> Bool
    /// The system's share sheet over `item` in `window`, at `anchor`, with `extras` after what macOS offers; `chose`
    /// hears which of those the person picked.
    func showSharingPicker(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: PlatformWindow?,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    )
    /// Asks which of `workspaces` a note shared with the person, titled `title`, goes in, starting at `suggested`, as a sheet
    /// on `window`; `turningOnSync` says choosing turns on iCloud sync for workspaces. `nil` when they cancel.
    func chooseWorkspace(
        forSharedNote title: String?,
        among workspaces: [InternalWorkspace],
        suggested: WorkspaceID,
        turningOnSync: Bool,
        in window: PlatformWindow?
    ) async -> WorkspaceID?
    /// Tells the person something they can only acknowledge.
    func showNotice(_ message: String, detail: String)
    /// Shows `message` as under way, as a sheet on `window` or a panel of its own, until the returned closure ends it. Its
    /// Cancel calls `cancel`.
    func showWait(_ message: String, in window: PlatformWindow?, cancel: @escaping () -> Void) -> () -> Void
}

/// What stands between a closed window's edits and the disk.
package enum UnsavedEditsSituation: Equatable {
    case saveFailed(String?)
    /// The file changed on disk meanwhile.
    case conflict
    case deleted
    /// The file can't be written any more: nothing saves it.
    case readOnly

    package var explanation: String {
        switch self {
        case .saveFailed(let reason):
            (reason.map { $0 + " " } ?? "") + "Try saving again, or discard them?"
        case .conflict:
            "The file changed on disk while you were editing it. Keep your version, or discard your changes?"
        case .deleted:
            "The file was deleted. Restore it with your changes, or discard them?"
        case .readOnly:
            "The file is read-only now, so they can't be saved."
        }
    }

    /// The button that saves, or `nil` when nothing can.
    package var saveAction: String? {
        switch self {
        case .saveFailed:
            "Try Again"
        case .conflict:
            "Keep My Version"
        case .deleted:
            "Restore"
        case .readOnly:
            nil
        }
    }
}
