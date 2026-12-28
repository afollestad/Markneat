import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import UniformTypeIdentifiers

/// What a window asks of the system beyond `AppSystem`: pickers, exports, sharing, and sheets shown over it.
@MainActor
package protocol WindowSystem: AppSystem {
    /// Whether the editors' beep sounds, which tells the person an image or sketch was refused.
    var editorsBeep: Bool { get }
    /// As `showNotice(_:detail:)`, over whatever `window` shows, returning once it's read.
    func showNotice(_ message: String, detail: String, in window: PlatformWindow?) async
    /// Whether `openFile` shows a file in Markneat, where it can run nothing, so it's opened unasked.
    var previewsFiles: Bool { get }
    /// Opens the file a link leads to in its own app, or previews it over `window` (`previewsFiles`), saying so when it can't.
    func openFile(_ url: URL, in window: PlatformWindow?) async
    /// The image files the person picks to insert, or none when they cancel.
    func chooseImages() async -> ChosenImages
    /// The canvas, over `window`, `width` points wide, on `editing` or a new sketch: what the person drew, or
    /// `nil` when they cancel, change nothing, or have been told `editing` can't be read. One whose window went
    /// first is unfinished (`SketchFile.isUnfinished`).
    func drawSketch(editing: SketchFile?, width: CGFloat, in window: PlatformWindow?) async -> SketchFile?
    /// What's drawn so far on the canvas open over `window`, for `SketchDrafts`, where the app can end with no word of it;
    /// `nil` when nothing is, or it's of a locked image.
    func openSketch(in window: PlatformWindow?) -> SketchFile?
    /// Ends the canvas open over `window`, as its Done does.
    func finishSketch(in window: PlatformWindow?)
    /// Closes the print panel open over `window`, which shows the pages of a note locking now.
    func endPrint(in window: PlatformWindow?)
    /// Waits for every sheet and alert over `window` to close; `false` when it was cancelled.
    func sheetsClose(in window: PlatformWindow) async -> Bool
    /// The folder the person picks to import into a new iCloud workspace, or `nil` when they cancel; reading it takes
    /// its security-scoped access.
    func chooseFolderToImport(in window: PlatformWindow?) async -> URL?
    /// Exports the workspace `name` into a folder wherever the person picks, which `write` is given to write its copy in,
    /// saying whether it did: the Mac asks where first, iOS once it's written.
    func exportFolder(of name: String, in window: PlatformWindow?, write: (URL) async -> Bool) async
    /// Exports a file of `type`, which `write` writes at the URL it's given, named `suggestedName` or what the person
    /// renames it to, as `exportFolder` does.
    func exportFile(suggestedName: String, type: UTType, in window: PlatformWindow?, write: (URL) async -> Bool) async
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
    /// Shows `message` as under way, as a sheet on `window` or a panel of its own, until the returned closure ends it. Its
    /// Cancel calls `cancel`.
    func showWait(_ message: String, in window: PlatformWindow?, cancel: @escaping () -> Void) -> () -> Void
}
