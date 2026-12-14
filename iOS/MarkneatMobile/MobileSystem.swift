import MarkneatKit
import MarkneatUI
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The system as iOS offers it: Files instead of Finder, document pickers instead of panels, and alerts and sheets
/// presented over the window in front.
final class MobileSystem: AppSystem {
    /// The picker showing, which holds its delegate weakly.
    private var picking: PickerDelegate?

    /// Files shows the folder the first item is in; it has no way to select an item.
    func reveal(_ urls: [URL]) {
        guard let folder = urls.first?.deletingLastPathComponent(),
              var components = URLComponents(url: folder, resolvingAgainstBaseURL: false) else {
            return
        }
        components.scheme = "shareddocuments"
        if let url = components.url {
            UIApplication.shared.open(url)
        }
    }

    func openExternally(_ url: URL) {
        UIApplication.shared.open(url)
    }

    /// Never asked: Settings ▸ iCloud has no button for it on iOS (`PlatformWords.opensICloudSettings`).
    func openICloudSettings() {}

    /// Folders only: a file picked alone opens in its folder, which Files gives no access to. One at a time on iPhone,
    /// whose one scene shows one workspace.
    func chooseItemsToOpen() async -> [URL] {
        await pick([.folder], allowsMultiple: UIApplication.shared.supportsMultipleScenes)
    }

    /// From Photos, which needs no permission, or from Files, copied: the copies are the photo picker's too, in the
    /// temporary folder, which the system empties.
    func chooseImages() async -> [URL] {
        let choices = [
            AlertChoice<ImageSource?>(title: "Photos", style: .default, answer: .photos),
            AlertChoice(title: "Files", style: .default, answer: .files),
            AlertChoice(title: "Cancel", style: .cancel, answer: nil)
        ]
        switch await ask("Insert Images From", detail: nil, choices, sheet: true, unanswered: .some(nil)) {
        case .photos:
            var configuration = PHPickerConfiguration()
            configuration.filter = .images
            configuration.selectionLimit = 0
            // JPEG for HEIC, which few Markdown renderers show.
            configuration.preferredAssetRepresentationMode = .compatible
            return await pick(PHPickerViewController(configuration: configuration))
        case .files:
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
            picker.allowsMultipleSelection = true
            return await pick(picker)
        case nil:
            return []
        }
    }

    func chooseFolderToImport(in window: PlatformWindow?) async -> URL? {
        await pick([.folder], allowsMultiple: false, in: window).first
    }

    /// An export goes out through the exporting picker once written, which this doesn't do, so it reads as cancelled.
    func chooseExportFolder(for name: String, in window: PlatformWindow?) async -> URL? {
        nil
    }

    func chooseExportDestination(suggestedName: String, type: UTType, in window: PlatformWindow?) async -> URL? {
        nil
    }

    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool {
        var choices: [AlertChoice<Bool>] = situation.saveAction.map { [AlertChoice(title: $0, style: .default, answer: true)] } ?? []
        choices.append(AlertChoice(title: "Discard Changes", style: .destructive, answer: false))
        // Unanswered, it asks again: saving would keep this version over a conflict's, and discarding loses the edits.
        return await ask("Changes to “\(fileName)” haven't been saved.", detail: situation.explanation, choices, unanswered: nil)
    }

    func askToStopSharing(_ message: String, detail: String) async -> Bool {
        let choices = [
            AlertChoice(title: "Cancel", style: .cancel, answer: false),
            AlertChoice(title: "Stop Sharing", style: .destructive, answer: true)
        ]
        return await ask(message, detail: detail, choices, unanswered: false)
    }

    func showSharingPicker(
        _ item: NSItemProvider,
        extras: [SharingExtra],
        in window: PlatformWindow?,
        anchor: SharingAnchor?,
        chose: @escaping (SharingExtra) -> Void
    ) {
        let sheet = UIActivityViewController(activityItemsConfiguration: UIActivityItemsConfiguration(itemProviders: [item]))
        sheet.popoverPresentationController?.sourceView = anchor?.view
        sheet.popoverPresentationController?.sourceRect = anchor?.rect ?? .zero
        present(sheet, in: window)
    }

    /// Received notes wait in the inbox until the app asks where they go.
    func chooseWorkspace(
        forSharedNote title: String?,
        among workspaces: [InternalWorkspace],
        suggested: WorkspaceID,
        turningOnSync: Bool,
        in window: PlatformWindow?
    ) async -> WorkspaceID? {
        nil
    }

    func showNotice(_ message: String, detail: String) {
        let alert = UIAlertController(title: message, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, in: nil)
    }

    func showWait(_ message: String, in window: PlatformWindow?, cancel: @escaping () -> Void) -> () -> Void {
        let sheet = UIHostingController(rootView: WaitSheet(message: message, cancel: cancel))
        sheet.isModalInPresentation = true
        present(sheet, in: window)
        return { [weak sheet] in sheet?.dismiss(animated: true) }
    }

    private func pick(_ types: [UTType], allowsMultiple: Bool, in window: PlatformWindow? = nil) async -> [URL] {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.allowsMultipleSelection = allowsMultiple
        return await pick(picker, in: window)
    }

    /// What `picker`, a document or photo picker, picks.
    private func pick(_ picker: UIViewController, in window: PlatformWindow? = nil) async -> [URL] {
        if let picking {
            // A picker goes with its window's scene, without a word to its delegate.
            guard picking.picker == nil else {
                return []
            }
            picking.cancel()
        }
        return await withCheckedContinuation { continuation in
            let delegate = PickerDelegate { [weak self] urls in
                self?.picking = nil
                continuation.resume(returning: urls)
            }
            delegate.picker = picker
            (picker as? UIDocumentPickerViewController)?.delegate = delegate
            (picker as? PHPickerViewController)?.delegate = delegate
            picking = delegate
            // The picker shows a moment after it's presented, so only a missing window says it never will.
            if !present(picker, in: window) {
                delegate.cancel()
            }
        }
    }

    /// An alert of `choices` once a window is in front, as none is while the app is in the background; one that goes
    /// unanswered, as with its scene, answers `unanswered`, or when that's `nil` asks again in the next window in front.
    private func ask<Answer: Sendable>(
        _ message: String, detail: String?, _ choices: [AlertChoice<Answer>], sheet: Bool = false, unanswered: Answer?
    ) async -> Answer {
        while true {
            guard let window = frontWindow else {
                for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification) {
                    break
                }
                continue
            }
            // An alert goes unanswered with the sheet it showed over, and UIKit refuses one while that sheet goes.
            await transitionsEnd(in: window)
            let answer = await withCheckedContinuation { (continuation: CheckedContinuation<Answer?, Never>) in
                let answer = AlertAnswer<Answer>(continuation)
                // An iPad's action sheet points at a control, which no caller has.
                let style: UIAlertController.Style = sheet && window.traitCollection.userInterfaceIdiom == .phone ? .actionSheet : .alert
                let alert = UIAlertController(title: message, message: detail, preferredStyle: style)
                for choice in choices {
                    alert.addAction(UIAlertAction(title: choice.title, style: choice.style) { _ in answer.give(choice.answer) })
                }
                if !present(alert, in: window) {
                    answer.give(nil)
                }
            }
            if let answer = answer ?? unanswered {
                return answer
            }
        }
    }

    private var frontWindow: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .filter { $0.activationState == .foregroundActive }
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
        // Scenes side by side are all active; the key window is the one in use.
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    /// Presents over whatever `window`, or the window in front, already shows.
    @discardableResult
    private func present(_ controller: UIViewController, in window: PlatformWindow?) -> Bool {
        guard let top = (window ?? frontWindow).flatMap(Self.topController(in:)) else {
            return false
        }
        top.present(controller, animated: true)
        return true
    }

    private func transitionsEnd(in window: UIWindow) async {
        while let coordinator = Self.topController(in: window)?.transitionCoordinator {
            let queued = await withCheckedContinuation { continuation in
                let resume = OnceResume(continuation)
                if !coordinator.animate(alongsideTransition: nil, completion: { _ in resume(true) }) {
                    resume(false)
                }
            }
            // Past where its end can be waited for, the transition would be found again without a turn to finish in.
            guard queued else {
                return
            }
        }
    }

    private static func topController(in window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

private final class PickerDelegate: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    weak var picker: UIViewController?
    private var finish: (([URL]) -> Void)?

    init(finish: @escaping ([URL]) -> Void) {
        self.finish = finish
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish?(urls)
        finish = nil
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        cancel()
    }

    /// The photo picker stays until it's dismissed, as a document picker doesn't.
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !results.isEmpty else {
            cancel()
            return
        }
        let images = ProvidedImages(results.map(\.itemProvider))
        Task {
            let files = await images.files()
            finish?(files ?? [])
            finish = nil
        }
    }

    func cancel() {
        finish?([])
        finish = nil
    }
}

/// Resumes its continuation the first time it's called.
private final class OnceResume {
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func callAsFunction(_ value: Bool) {
        continuation?.resume(returning: value)
        continuation = nil
    }
}

private struct AlertChoice<Answer: Sendable> {
    let title: String
    let style: UIAlertAction.Style
    let answer: Answer
}

private enum ImageSource {
    case photos
    case files
}

/// Answers an alert's question once, and `nil` when the alert goes without a tap: the alert's actions hold it, so it
/// goes with them.
private final class AlertAnswer<Answer: Sendable> {
    private var continuation: CheckedContinuation<Answer?, Never>?

    init(_ continuation: CheckedContinuation<Answer?, Never>) {
        self.continuation = continuation
    }

    func give(_ answer: Answer?) {
        continuation?.resume(returning: answer)
        continuation = nil
    }

    isolated deinit {
        give(nil)
    }
}
