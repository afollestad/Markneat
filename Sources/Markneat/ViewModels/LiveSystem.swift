import AppKit
import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UniformTypeIdentifiers

/// The real macOS.
@MainActor
final class LiveSystem: MacSystem {
    private static let markdownType = UTType(importedAs: "net.daringfireball.markdown")

    func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func openExternally(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// The Apple Account pane's iCloud section. A macOS that doesn't know the anchor still opens Apple Account, one click
    /// from iCloud.
    func openICloudSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings?iCloud") {
            openExternally(url)
        }
    }

    var deviceCheck: DeviceCheck { .current }

    var editorsBeep: Bool { true }

    var previewsFiles: Bool { false }

    func openFile(_ url: URL, in window: NSWindow?) async {
        openExternally(url)
    }

    func showNotice(_ message: String, detail: String, in window: NSWindow?) async {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        _ = await answer(to: alert, over: window)
    }

    func chooseImages() async -> ChosenImages {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.prompt = "Insert"
        panel.message = "Choose images to insert. Any outside this file's folder are copied into an assets folder beside it."
        return ChosenImages(files: await panel.begin() == .OK ? panel.urls : [])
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

    func exportFolder(of name: String, in window: NSWindow?, write: (URL) async -> Bool) async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Export"
        panel.message = "Choose where to put a copy of “\(name)”. It goes in a folder of its own, named after the workspace."
        if let parent = await Self.choose(with: panel, in: window) {
            _ = await write(parent)
        }
    }

    private static func choose(with panel: NSOpenPanel, in window: NSWindow?) async -> URL? {
        let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        return response == .OK ? panel.url : nil
    }

    func exportFile(suggestedName: String, type: UTType, in window: NSWindow?, write: (URL) async -> Bool) async {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        panel.prompt = "Export"
        let response = if let window { await panel.beginSheetModal(for: window) } else { await panel.begin() }
        if response == .OK, let url = panel.url {
            _ = await write(url)
        }
    }

    func run(_ operation: NSPrintOperation, in window: NSWindow?) async -> Bool {
        guard let window else {
            return operation.run()
        }
        // Queued behind another sheet, the panel would come up over a note locked since, which `endPrint` can't stop.
        if operation.showsPrintPanel, await !sheetsClose(in: window) {
            return false
        }
        return await withCheckedContinuation { continuation in
            PrintOperationEnd.run(operation, in: window) { continuation.resume(returning: $0) }
        }
    }

    func endPrint(in window: NSWindow?) {
        if let window, PrintOperationEnd.windows.contains(window), let panel = window.sheets.first(where: { $0.identifier != Self.alert }) {
            window.endSheet(panel, returnCode: .cancel)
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

    var opensFilesAlone: Bool { false }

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

    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool {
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
        let response = await answer(to: alert)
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

    func askToRestartForUpdate(version: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "Restart to Update?"
        alert.informativeText = "Markneat \(version) is downloaded and verified. Markneat saves your changes, quits, installs it, and "
            + "opens again. You can also install it later from Settings ▸ Updates."
        let install = alert.addButton(withTitle: "Install & Relaunch")
        let later = alert.addButton(withTitle: "Later")
        // It can appear unasked, at launch or as a download ends, while someone is typing: a stray Return mustn't quit.
        install.keyEquivalent = ""
        later.keyEquivalent = "\u{1b}"
        return await answer(to: alert) == .alertFirstButtonReturn
    }

    /// Names an alert's window, which may come up between a print's panel and its progress.
    private static let alert = NSUserInterfaceItemIdentifier("alert")

    /// `alert`'s answer, with the app going on meanwhile, as relocking the notes behind it: as a sheet where a window shows,
    /// `window` first, which waits for one already on it.
    func answer(to alert: NSAlert, over window: NSWindow? = nil) async -> NSApplication.ModalResponse {
        // No window is main while another app is active.
        let windows = ([window, NSApp.mainWindow].compactMap(\.self) + NSApp.orderedWindows).filter { $0.isVisible && $0.canBecomeMain }
        guard let window = windows.first(where: { $0.attachedSheet == nil }) ?? windows.first else {
            // From the run loop: run in a task, it would keep every other one from the main actor until answered.
            return await withCheckedContinuation { answered in
                RunLoop.main.perform { MainActor.assumeIsolated { answered.resume(returning: alert.runModal()) } }
            }
        }
        alert.window.identifier = Self.alert
        // Settings can install an update meanwhile, which quits.
        alert.window.preventsApplicationTerminationWhenModal = false
        return await alert.beginSheetModal(for: window)
    }

    func showNotice(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        Task { await answer(to: alert) }
    }

    func askToStopSharing(_ message: String, detail: String) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Cancel")
        let stop = alert.addButton(withTitle: "Stop Sharing")
        stop.hasDestructiveAction = true
        return await answer(to: alert) == .alertSecondButtonReturn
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
    /// The windows one runs over, whose sheet is its panel, or its progress.
    static let windows = NSHashTable<NSWindow>.weakObjects()

    private let done: (Bool) -> Void
    private var keptAlive: PrintOperationEnd?

    private init(_ done: @escaping (Bool) -> Void) {
        self.done = done
    }

    static func run(_ operation: NSPrintOperation, in window: NSWindow, done: @escaping (Bool) -> Void) {
        let end = PrintOperationEnd { [weak window] success in
            windows.remove(window)
            done(success)
        }
        end.keptAlive = end
        windows.add(window)
        operation.runModal(for: window, delegate: end, didRun: #selector(printOperationDidRun(_:success:contextInfo:)), contextInfo: nil)
    }

    @objc private func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        keptAlive = nil
        done(success)
    }
}
