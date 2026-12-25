import MarkneatUI
import UIKit
import UniformTypeIdentifiers

/// Exports, written aside and then handed to the exporting picker, and prints, through the print panel.
extension MobileSystem {
    func exportFolder(of name: String, in window: PlatformWindow?, write: (URL) async -> Bool) async {
        await export(in: window, write: write)
    }

    func exportFile(suggestedName: String, type: UTType, in window: PlatformWindow?, write: (URL) async -> Bool) async {
        await export(in: window) { await write($0.appending(path: suggestedName)) }
    }

    /// Has `write` write an export into a folder of its own, then hands what's in that folder (an HTML page's images
    /// beside it too) to the exporting picker, which copies it where the person picks.
    private func export(in window: PlatformWindow?, write: (URL) async -> Bool) async {
        let folder = Self.exports.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer {
            try? FileManager.default.removeItem(at: folder)
        }
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              await write(folder),
              let written = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil),
              !written.isEmpty else {
            return
        }
        // SwiftUI closes the progress sheet the export ended in its next update, taking down a picker presented over it.
        if let window = live(window) {
            await nextCommit(in: window)
            await Self.transitionsEnd(in: window)
        }
        _ = await pick(UIDocumentPickerViewController(forExporting: written, asCopy: true), in: window)
    }

    func endPrint(in window: PlatformWindow?) {
        if let window, printPanel?.window === window {
            printPanel?.end()
        }
    }

    /// The print panel over `pdf`, titled `title`, in `window`, once what the print showed there has closed, as `export`
    /// waits; `false` when the person cancels it, it fails, or another window's shows, as the app has one panel.
    func printPDF(_ pdf: Data, title: String, in window: UIWindow?) async -> Bool {
        guard printPanel == nil, let window = live(window) else {
            return false
        }
        let panel = PrintPanel(window)
        printPanel = panel
        defer {
            printPanel = nil
        }
        await nextCommit(in: window)
        await Self.transitionsEnd(in: window)
        guard !panel.isEnded else {
            return false
        }
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo.printInfo()
        info.jobName = title
        info.outputType = .general
        controller.printInfo = info
        controller.printingItem = pdf
        // It presents in the window in front otherwise, which may be another.
        let parent = PrintParent(Self.topController(in: window))
        controller.delegate = parent
        var ending: (any NSObjectProtocol)?
        let completed = await withCheckedContinuation { continuation in
            let resume = OnceResume(continuation)
            // A panel ended by the app, or gone with its window's scene, may not say so, and would keep the next one out.
            panel.dismiss = {
                controller.dismiss(animated: false)
                resume(false)
            }
            let shown = controller.present(animated: true) { _, completed, _ in
                resume(completed)
            }
            if !shown {
                resume(false)
            }
            ending = NotificationCenter.default.addObserver(
                forName: UIScene.didDisconnectNotification, object: window.windowScene, queue: .main
            ) { _ in
                MainActor.assumeIsolated { panel.end() }
            }
        }
        ending.map(NotificationCenter.default.removeObserver)
        if panel.isEnded {
            // UIKit ignores a dismissal while the panel is still coming up.
            await nextCommit(in: window)
            await Self.transitionsEnd(in: window)
            controller.dismiss(animated: false)
        }
        // The shared controller would hold the pages until the next print.
        controller.printingItem = nil
        controller.delegate = nil
        withExtendedLifetime(parent) {}
        return completed
    }

    /// Once the views' changes so far are on screen in `window`, presentations SwiftUI starts or ends there among them.
    func nextCommit(in window: UIWindow) async {
        let link = UIUpdateLink(view: window)
        _ = await withCheckedContinuation { continuation in
            let resume = OnceResume(continuation)
            link.addAction(to: .afterCATransactionCommit) { _, _ in resume(true) }
            link.requiresContinuousUpdates = true
            link.isEnabled = true
            // For the background, where no frame comes. Alone it would wait for the transaction's animations too, and a
            // caret's blink never ends.
            CATransaction.setCompletionBlock { resume(true) }
        }
        link.isEnabled = false
    }
}

/// A print's panel in its window, from before it shows until it closes.
final class PrintPanel {
    private(set) weak var window: UIWindow?
    private(set) var isEnded = false
    /// Takes the panel down once it shows.
    var dismiss: () -> Void = {}

    init(_ window: UIWindow) {
        self.window = window
    }

    func end() {
        isEnded = true
        dismiss()
    }
}

/// Where the print panel presents: the controller holds its delegate weakly.
private final class PrintParent: NSObject, UIPrintInteractionControllerDelegate {
    private weak var parent: UIViewController?

    init(_ parent: UIViewController?) {
        self.parent = parent
    }

    func printInteractionControllerParentViewController(_ printInteractionController: UIPrintInteractionController) -> UIViewController? {
        parent
    }
}
