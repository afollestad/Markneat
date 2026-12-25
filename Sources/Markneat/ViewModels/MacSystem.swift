import AppKit
import MarkneatUI

/// What the Mac app alone asks of macOS.
@MainActor
protocol MacSystem: WindowSystem {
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
    /// Asks whether to quit though edits to `fileNames` couldn't be saved.
    func confirmQuitLosingEdits(fileNames: [String]) -> Bool
    /// Asks whether to quit and install the downloaded Markneat `version` now.
    func askToRestartForUpdate(version: String) async -> Bool
}

/// Here, not in `LiveSystem`: a test's windows and sheets are real, so its `MacSystem` waits for them too.
extension MacSystem {
    func sheetsClose(in window: NSWindow) async -> Bool {
        guard window.attachedSheet != nil else {
            return !Task.isCancelled
        }
        let ends = NotificationCenter.default.notifications(named: NSWindow.didEndSheetNotification, object: window).map { _ in }
        // A sheet that waited its turn is up already.
        for await _ in ends where window.attachedSheet == nil {
            return !Task.isCancelled
        }
        return false
    }
}
