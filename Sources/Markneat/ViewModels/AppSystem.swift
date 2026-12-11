import AppKit
import MarkneatKit
import UniformTypeIdentifiers

/// What the app asks of macOS beyond its own files: Finder, the Open panel, links, and the default Markdown app.
/// Tests inject a fake, so nothing reaches the real Finder, panels, or Launch Services.
@MainActor
protocol AppSystem: AnyObject {
    func reveal(_ urls: [URL])
    func openExternally(_ url: URL)
    /// The files and folders the person picks in an Open panel, or none when they cancel.
    func chooseItemsToOpen() async -> [URL]
    /// The image files the person picks to insert, or none when they cancel.
    func chooseImages() async -> [URL]
    /// The folder the person picks to import into a new iCloud workspace, or `nil` when they cancel.
    func chooseFolderToImport(in window: NSWindow?) async -> URL?
    /// The folder the person picks to export the workspace `name` into, or `nil` when they cancel.
    func chooseExportFolder(for name: String, in window: NSWindow?) async -> URL?
    /// Where the person saves an export, starting from `suggestedName`, or `nil` when they cancel.
    func chooseExportDestination(suggestedName: String, type: UTType, in window: NSWindow?) async -> URL?
    /// Runs a print operation (the print panel, or a PDF's save) as a sheet on `window`; `false` when it didn't finish.
    func run(_ operation: NSPrintOperation, in window: NSWindow?) async -> Bool
    /// Page Setup, changing `info`, as a sheet on `window`.
    func runPageSetup(_ info: NSPrintInfo, in window: NSWindow?) async
    var isDefaultMarkdownApp: Bool { get }
    /// Throws only when the change fails: macOS may ask the person first, and their keeping another app is no failure.
    func makeDefaultMarkdownApp() async throws
    /// Asks, once, whether Markneat should open Markdown files.
    func askToBecomeDefaultMarkdownApp() -> Bool
    /// Says Markneat already opens Markdown files.
    func showAlreadyDefaultMarkdownApp()
    /// Says Markneat couldn't be made the app that opens Markdown files, and why.
    func showDefaultMarkdownAppFailure(reason: String)
    /// Asks what to do with edits to `fileName` that couldn't be saved as its window closed: `true` does what
    /// `situation` allows to save them (try again, keep this version, restore the file), `false` discards them.
    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) -> Bool
    /// Asks whether to quit though edits to `fileNames` couldn't be saved.
    func confirmQuitLosingEdits(fileNames: [String]) -> Bool
    /// Asks whether to quit and install the downloaded Markneat `version` now.
    func askToRestartForUpdate(version: String) -> Bool
    /// Asks whether a deletion made here may stop sharing: `true` stops it, `false` brings back what it deleted.
    func askToStopSharing(_ message: String, detail: String) -> Bool
    /// The system's share sheet over `item` in `window`, at `anchor`, with `extras` after what macOS offers; `chose`
    /// hears which of those the person picked.
    func showSharingPicker(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: NSWindow?,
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
        in window: NSWindow?
    ) async -> WorkspaceID?
    /// Tells the person something they can only acknowledge.
    func showNotice(_ message: String, detail: String)
    /// Shows `message` as under way, as a sheet on `window` or a panel of its own, until the returned closure ends it. Its
    /// Cancel calls `cancel`.
    func showWait(_ message: String, in window: NSWindow?, cancel: @escaping () -> Void) -> () -> Void
}

/// What stands between a closed window's edits and the disk.
enum UnsavedEditsSituation: Equatable {
    case saveFailed(String?)
    /// The file changed on disk meanwhile.
    case conflict
    case deleted
    /// The file can't be written any more: nothing saves it.
    case readOnly

    var explanation: String {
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
    var saveAction: String? {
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

/// The real macOS.
@MainActor
final class LiveSystem: AppSystem {
    private static let markdownType = UTType(importedAs: "net.daringfireball.markdown")

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func openExternally(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func chooseImages() async -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "Insert"
        panel.message = "Choose images to insert. Any outside this file's folder are copied into an assets folder beside it."
        return await panel.begin() == .OK ? panel.urls : []
    }

    func chooseFolderToImport(in window: NSWindow?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Import"
        panel.message = "Choose a folder to copy into a new iCloud workspace. The folder itself stays as it is."
        return await Self.choose(with: panel, in: window)
    }

    func chooseExportFolder(for name: String, in window: NSWindow?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.message = "Choose where to put a copy of “\(name)”. It goes in a folder of its own, named after the workspace."
        return await Self.choose(with: panel, in: window)
    }

    private static func choose(with panel: NSOpenPanel, in window: NSWindow?) async -> URL? {
        let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return response == .OK ? panel.url : nil
    }

    func chooseExportDestination(suggestedName: String, type: UTType, in window: NSWindow?) async -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return response == .OK ? panel.url : nil
    }

    func run(_ operation: NSPrintOperation, in window: NSWindow?) async -> Bool {
        guard let window else {
            return operation.run()
        }
        return await withCheckedContinuation { continuation in
            PrintOperationEnd.run(operation, in: window) { continuation.resume(returning: $0) }
        }
    }

    func runPageSetup(_ info: NSPrintInfo, in window: NSWindow?) async {
        let layout = NSPageLayout()
        guard let window else {
            layout.runModal(with: info)
            return
        }
        await withCheckedContinuation { continuation in
            layout.beginSheet(using: info, on: window) { _ in continuation.resume() }
        }
    }

    func chooseItemsToOpen() async -> [URL] {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [Self.markdownType, .folder]
        panel.prompt = "Open"
        panel.message = "Choose a folder to open as a workspace, or Markdown files to open in their folders."
        return await panel.begin() == .OK ? panel.urls : []
    }

    var isDefaultMarkdownApp: Bool {
        NSWorkspace.shared.urlForApplication(toOpen: Self.markdownType)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    func makeDefaultMarkdownApp() async throws {
        do {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: Self.markdownType)
        } catch where Self.isDeclined(error) {
            // They kept their app when macOS asked.
        }
    }

    /// Whether `error` is the person declining macOS's own question rather than the change failing: a cancellation,
    /// in Cocoa's terms or as `userCanceledErr`.
    static func isDeclined(_ error: any Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSCocoaErrorDomain && error.code == NSUserCancelledError)
            || (error.domain == NSOSStatusErrorDomain && error.code == userCanceledErr)
    }

    func askToBecomeDefaultMarkdownApp() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Make Markneat your default Markdown app?"
        alert.informativeText = "Markdown files you open from Finder will open in Markneat. You can change this later in Settings."
        alert.addButton(withTitle: "Make Default")
        alert.addButton(withTitle: "Not Now")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func showAlreadyDefaultMarkdownApp() {
        let alert = NSAlert()
        alert.messageText = "Markneat is already your default Markdown app."
        alert.informativeText = "Markdown files you open from Finder open in Markneat."
        alert.runModal()
    }

    func showDefaultMarkdownAppFailure(reason: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Markneat couldn't become your default Markdown app."
        alert.informativeText = reason
        alert.runModal()
    }

    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Changes to “\(fileName)” haven't been saved."
        alert.informativeText = situation.explanation
        if let action = situation.saveAction {
            alert.addButton(withTitle: action)
        }
        let discard = alert.addButton(withTitle: "Discard Changes")
        discard.hasDestructiveAction = true
        // Shown even when nothing can save them, so they're never discarded without a word.
        let response = alert.runModal()
        return situation.saveAction != nil && response == .alertFirstButtonReturn
    }

    func confirmQuitLosingEdits(fileNames: [String]) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = fileNames.count == 1
            ? "Changes to “\(fileNames[0])” couldn't be saved."
            : "Changes to \(fileNames.count) files couldn't be saved."
        alert.informativeText = "If you quit now, they'll be lost."
        alert.addButton(withTitle: "Cancel")
        let quit = alert.addButton(withTitle: "Quit Anyway")
        quit.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func askToRestartForUpdate(version: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Restart to Update?"
        alert.informativeText = "Markneat \(version) is downloaded and verified. Markneat saves your changes, quits, installs it, and "
            + "opens again. You can also install it later from Settings ▸ Updates."
        let install = alert.addButton(withTitle: "Install & Relaunch")
        let later = alert.addButton(withTitle: "Later")
        // It can appear unasked, at launch or as a download ends, while someone is typing: a stray Return mustn't quit.
        install.keyEquivalent = ""
        later.keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    func askToStopSharing(_ message: String, detail: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Cancel")
        let stop = alert.addButton(withTitle: "Stop Sharing")
        stop.hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func showSharingPicker(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: NSWindow?,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    ) {
        SharingPicker.show(item, extras: extras, in: window, anchor: anchor, chose: chose)
    }
}

/// Hears when a print operation run as a sheet ends: AppKit reports it to a selector, on an object it doesn't keep, so
/// each keeps itself until then.
private final class PrintOperationEnd: NSObject {
    private let done: (Bool) -> Void
    private var keptAlive: PrintOperationEnd?

    private init(_ done: @escaping (Bool) -> Void) {
        self.done = done
    }

    static func run(_ operation: NSPrintOperation, in window: NSWindow, done: @escaping (Bool) -> Void) {
        let end = PrintOperationEnd(done)
        end.keptAlive = end
        operation.runModal(for: window, delegate: end, didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        keptAlive = nil
        done(success)
    }
}
