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
            await nextCommit()
            await transitionsEnd(in: window)
        }
        _ = await pick(UIDocumentPickerViewController(forExporting: written, asCopy: true), in: window)
    }

    func endPrint(in window: PlatformWindow?) {
        if isShowingPrintPanel {
            UIPrintInteractionController.shared.dismiss(animated: false)
        }
    }

    /// The print panel over `pdf`, titled `title`, in `window`, once what the print showed there has closed, as `export`
    /// waits; `false` when the person cancels it, it fails, or another window's shows, as the app has one panel.
    func printPDF(_ pdf: Data, title: String, in window: UIWindow?) async -> Bool {
        guard !isShowingPrintPanel, let window = live(window) else {
            return false
        }
        isShowingPrintPanel = true
        defer {
            isShowingPrintPanel = false
        }
        await nextCommit()
        await transitionsEnd(in: window)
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
            let shown = controller.present(animated: true) { _, completed, _ in
                resume(completed)
            }
            if !shown {
                resume(false)
            }
            // A panel that goes with its window's scene may not say so, as a picker doesn't, and would keep the next one out.
            ending = NotificationCenter.default.addObserver(
                forName: UIScene.didDisconnectNotification, object: window.windowScene, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    controller.dismiss(animated: false)
                    resume(false)
                }
            }
        }
        ending.map(NotificationCenter.default.removeObserver)
        // The shared controller would hold the pages until the next print.
        controller.printingItem = nil
        controller.delegate = nil
        withExtendedLifetime(parent) {}
        return completed
    }

    /// Once the views' changes so far are on screen, presentations SwiftUI starts or ends there among them.
    private func nextCommit() async {
        await withCheckedContinuation { continuation in
            CATransaction.setCompletionBlock { continuation.resume() }
        }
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
