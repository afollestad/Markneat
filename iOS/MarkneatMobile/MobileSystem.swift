import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The system as iOS offers it: Files instead of Finder, document pickers instead of panels, and alerts and sheets
/// presented over the window in front.
final class MobileSystem: WindowSystem {
    /// Waits that ended under something else shown over them, which close once it goes: dismissing one dismisses all
    /// that's over it.
    private var endedWaits: [UIViewController] = []
    /// Grows whenever UIKit may take a question it refused: a scene came to the front, or what it was still loading, as a
    /// picker, came up.
    private var chances = 0
    private var awaitingChance: [CheckedContinuation<Void, Never>] = []
    /// Where exports are written before the picker takes them.
    static let exports = FileManager.default.temporaryDirectory.appending(path: "Exports", directoryHint: .isDirectory)

    /// The print whose panel shows, which the app has one of.
    var printPanel: PrintPanel?

    private let currentDeviceCheck: () -> DeviceCheck

    /// Clears what exports and imports left when the app last ended mid-way; none runs yet.
    init(deviceCheck: @escaping () -> DeviceCheck = { .current }) {
        currentDeviceCheck = deviceCheck
        try? FileManager.default.removeItem(at: ProvidedImages.copies)
        try? FileManager.default.removeItem(at: Self.exports)
        NotificationCenter.default.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.chanceCame()
            }
        }
    }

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

    var deviceCheck: DeviceCheck { currentDeviceCheck() }

    var editorsBeep: Bool { false }

    /// Folders only: a file picked alone opens in its folder, which Files gives no access to. One at a time on iPhone,
    /// whose one scene shows one workspace.
    func chooseItemsToOpen() async -> [URL] {
        await pick([.folder], allowsMultiple: UIApplication.shared.supportsMultipleScenes)
    }

    /// Full screen over `window`; nothing once its scene goes.
    func drawSketch(editing: SketchFile?, width: CGFloat, in window: PlatformWindow?) async -> SketchFile? {
        var original: Sketch?
        if let editing {
            guard let sketch = Sketch(png: editing.png) else {
                return nil
            }
            original = sketch
        }
        guard let window = live(window) else {
            return nil
        }
        await Self.transitionsEnd(in: window)
        let screen = SketchScreen(editing: original, from: editing, width: width, ink: UIColor.label.resolvedColor(with: window.traitCollection))
        let finished = await withCheckedContinuation { (continuation: CheckedContinuation<Sketch?, Never>) in
            let answer = OnceAnswer<Sketch>(continuation)
            screen.finish = { answer.give($0) }
            let navigation = UINavigationController(rootViewController: screen)
            // Over, not in place of, the note: taken out of the window, its screen closes it.
            navigation.modalPresentationStyle = .overFullScreen
            // Over the note, which VoiceOver would otherwise reach.
            navigation.view.accessibilityViewIsModal = true
            if present(navigation, in: window) {
                window.windowScene.map(answer.endWith)
            } else {
                answer.give(nil)
            }
        }
        if let window = live(window) {
            await Self.transitionsEnd(in: window)
        }
        closeEndedWaits()
        guard let finished, let png = finished.png() else {
            var unfinished = screen.unfinished
            unfinished?.isUnfinished = true
            return unfinished
        }
        return SketchFile(png: png, size: finished.canvasSize)
    }

    func openSketch(in window: PlatformWindow?) -> SketchFile? {
        sketchScreen(in: window)?.unfinished
    }

    func finishSketch(in window: PlatformWindow?) {
        // In the background, a transition might never end, which `drawSketch` waits for.
        sketchScreen(in: window)?.end(done: true, animated: false)
    }

    private func sketchScreen(in window: PlatformWindow?) -> SketchScreen? {
        var top = live(window)?.rootViewController
        while let presented = top?.presentedViewController {
            if let screen = (presented as? UINavigationController)?.viewControllers.first as? SketchScreen {
                return screen
            }
            top = presented
        }
        return nil
    }

    /// From Photos, which needs no permission, or from Files. Either picker hands over copies, which must not outlive the
    /// import: a locked note's would stay readable in the temporary folder.
    func chooseImages() async -> ChosenImages {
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
            return ProvidedImages.gathered(await pick(picker).files)
        case nil:
            return ChosenImages(files: [])
        }
    }

    func chooseFolderToImport(in window: PlatformWindow?) async -> URL? {
        await pick([.folder], allowsMultiple: false, in: window).first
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
        guard let window = live(window) else {
            return
        }
        present(SharingSheet.make(item, extras: extras, in: window, anchor: anchor, chose: chose), in: window)
    }

    /// In the window in front, as `ask` does.
    func chooseWorkspace(
        forSharedNote title: String?,
        among workspaces: [InternalWorkspace],
        suggested: WorkspaceID,
        turningOnSync: Bool,
        in window: PlatformWindow?
    ) async -> WorkspaceID? {
        let question = SharedNoteWorkspaceQuestion(title: title, turningOnSync: turningOnSync)
        // The caller may suggest a workspace it doesn't offer, as the Mac's pop-up then starts at the first.
        let chosen = workspaces.contains { $0.id == suggested } ? suggested : workspaces.first?.id ?? suggested
        return await ask(unanswered: nil) { _, answer in
            let sheet = UIHostingController(rootView: SharedNoteWorkspaceSheet(
                question: question, workspaces: workspaces, chosen: chosen
            ) { answer.give($0) })
            // Answered only by its buttons: one that goes with its scene asks again.
            sheet.isModalInPresentation = true
            sheet.modalPresentationStyle = .formSheet
            sheet.sheetPresentationController?.detents = [.medium(), .large()]
            return sheet
        }
    }

    func showNotice(_ message: String, detail: String) {
        Task {
            await ask(message, detail: detail, [AlertChoice(title: "OK", style: .default, answer: ())], unanswered: ())
        }
    }

    /// Shown again when it goes with what it showed over, as a sheet that was still coming up when it was to close, but not
    /// once `window` closed.
    func showNotice(_ message: String, detail: String, in window: PlatformWindow?) async {
        // As an export waits for its progress sheet to close.
        if let window = live(window) {
            await nextCommit(in: window)
        }
        await ask(
            message, detail: detail, [AlertChoice(title: "OK", style: .default, answer: ())],
            unanswered: window == nil || live(window) === window ? nil : (), in: window
        )
    }

    func showWait(_ message: String, in window: PlatformWindow?, cancel: @escaping () -> Void) -> () -> Void {
        let sheet = UIHostingController(rootView: WaitSheet(message: message, cancel: cancel))
        sheet.isModalInPresentation = true
        sheet.modalPresentationStyle = .formSheet
        sheet.preferredContentSize = sheet.sizeThatFits(in: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
        let height = sheet.preferredContentSize.height
        sheet.sheetPresentationController?.detents = [.custom { _ in height }]
        let showing = Task {
            guard let window = live(window) else {
                return
            }
            // UIKit refuses a presentation while another one comes or goes.
            await Self.transitionsEnd(in: window)
            if !Task.isCancelled {
                present(sheet, in: window)
            }
        }
        return { [weak self] in
            showing.cancel()
            self?.endedWaits.append(sheet)
            self?.closeEndedWaits()
        }
    }

    private func closeEndedWaits() {
        for sheet in endedWaits {
            // Through its presenter, whose view is in the window before the sheet's is.
            let scene = sheet.presentingViewController?.viewIfLoaded?.window?.windowScene
            guard let scene, scene.activationState != .unattached else {
                // Never shown, or gone with its scene.
                endedWaits.removeAll { $0 === sheet }
                continue
            }
            guard sheet.presentedViewController == nil else {
                // `show` and `pick` try again once what's over it goes.
                continue
            }
            if sheet.transitionCoordinator != nil, let window = sheet.viewIfLoaded?.window {
                Task {
                    await Self.transitionsEnd(in: window)
                    closeEndedWaits()
                }
                continue
            }
            endedWaits.removeAll { $0 === sheet }
            // A wait over another one lets that one close.
            sheet.dismiss(animated: true) { [weak self] in self?.closeEndedWaits() }
        }
    }

    private func pick(_ types: [UTType], allowsMultiple: Bool, in window: PlatformWindow? = nil) async -> [URL] {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: types)
        picker.allowsMultipleSelection = allowsMultiple
        return await pick(picker, in: window).files
    }

    /// What `picker`, a document or photo picker, picks.
    func pick(_ picker: UIViewController, in window: PlatformWindow? = nil) async -> ChosenImages {
        // The picker holds its delegate weakly.
        let delegate = PickerDelegate()
        let picked = await withCheckedContinuation { continuation in
            delegate.finish = { continuation.resume(returning: $0) }
            (picker as? UIDocumentPickerViewController)?.delegate = delegate
            (picker as? PHPickerViewController)?.delegate = delegate
            // The photo picker takes its presenter a moment after it's presented, so only a missing window says it never
            // will.
            guard let window = live(window) else {
                delegate.cancel()
                return
            }
            present(picker, in: window)
            window.windowScene.map(delegate.endWith)
        }
        withExtendedLifetime(delegate) {}
        if let window = live(window) {
            await Self.transitionsEnd(in: window)
        }
        closeEndedWaits()
        return picked
    }

    /// An alert of `choices`.
    @discardableResult
    private func ask<Answer: Sendable>(
        _ message: String, detail: String?, _ choices: [AlertChoice<Answer>], sheet: Bool = false,
        unanswered: @autoclosure () -> Answer?, in window: UIWindow? = nil
    ) async -> Answer {
        await ask(unanswered: unanswered(), in: window) { window, answer in
            // An iPad's action sheet points at a control, which no caller has.
            let style: UIAlertController.Style = sheet && window.traitCollection.userInterfaceIdiom == .phone ? .actionSheet : .alert
            let alert = UIAlertController(title: message, message: detail, preferredStyle: style)
            for choice in choices {
                alert.addAction(UIAlertAction(title: choice.title, style: choice.style) { _ in answer.give(choice.answer) })
            }
            return alert
        }
    }

    /// What `question` makes, as `show` shows it; one that goes unanswered answers `unanswered`, or when that's `nil` asks
    /// again, once UIKit may take it if it was refused (`chances`).
    private func ask<Answer: Sendable>(
        unanswered: @autoclosure () -> Answer?, in window: UIWindow? = nil,
        _ question: (UIWindow, OnceAnswer<Answer>) -> UIViewController
    ) async -> Answer {
        while true {
            let before = chances
            let (shown, answer) = await show(question, in: window)
            if let answer = answer ?? unanswered() {
                return answer
            }
            if !shown, chances == before {
                await withCheckedContinuation { awaitingChance.append($0) }
            }
        }
    }

    private func chanceCame() {
        chances += 1
        let waiting = awaitingChance
        awaitingChance = []
        waiting.forEach { $0.resume() }
    }

    /// Shows what `question` makes over `window`, or over the window in front once one is, as none is while the app is in
    /// the background, and waits for the answer it gives: `nil` once it goes unanswered, as with its scene, or when UIKit
    /// refuses it.
    private func show<Answer: Sendable>(
        _ question: (UIWindow, OnceAnswer<Answer>) -> UIViewController, in window: UIWindow?
    ) async -> (shown: Bool, answer: Answer?) {
        let window = if let live = live(window) { live } else { await windowInFront() }
        // A question goes unanswered with the sheet it showed over, and UIKit refuses one while that sheet goes.
        await Self.transitionsEnd(in: window)
        var shown = true
        let answer = await withCheckedContinuation { (continuation: CheckedContinuation<Answer?, Never>) in
            let answer = OnceAnswer<Answer>(continuation)
            if present(question(window, answer), in: window) {
                window.windowScene.map(answer.endWith)
            } else {
                shown = false
                answer.give(nil)
            }
        }
        await Self.transitionsEnd(in: window)
        closeEndedWaits()
        return (shown, answer)
    }

    private func windowInFront() async -> UIWindow {
        while true {
            if let window = frontWindow {
                return window
            }
            await nextActivation()
        }
    }

    private func nextActivation() async {
        for await _ in NotificationCenter.default.notifications(named: UIScene.didActivateNotification) {
            break
        }
    }

    /// `window` while its scene is there, or else the window in front: a caller may hold one past its scene.
    func live(_ window: UIWindow?) -> UIWindow? {
        guard let scene = window?.windowScene, scene.activationState != .unattached else {
            return frontWindow
        }
        return window
    }

    private var frontWindow: UIWindow? {
        let windows = UIApplication.shared.connectedScenes
            .filter { $0.activationState == .foregroundActive }
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
        // Scenes side by side are all active; the key window is the one in use.
        return windows.first(where: \.isKeyWindow) ?? windows.first
    }

    /// Presents over whatever `window`, or the window in front, already shows; `false` when UIKit refuses to, which it
    /// says only in the log.
    @discardableResult
    private func present(_ controller: UIViewController, in window: PlatformWindow?) -> Bool {
        guard let top = live(window).flatMap(Self.topController(in:)) else {
            return false
        }
        top.present(controller, animated: true) { [weak self] in self?.chanceCame() }
        return controller.presentingViewController != nil
    }

    static func transitionsEnd(in window: UIWindow) async {
        while let coordinator = topController(in: window)?.transitionCoordinator {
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

    static func topController(in window: UIWindow) -> UIViewController? {
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

/// Resumes its continuation the first time it's called.
final class OnceResume {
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

/// Answers a question once, and `nil` when what asks it goes unanswered: what asks holds it, so it goes with that.
private final class OnceAnswer<Answer: Sendable> {
    private var continuation: CheckedContinuation<Answer?, Never>?
    private var ending: (any NSObjectProtocol)?

    init(_ continuation: CheckedContinuation<Answer?, Never>) {
        self.continuation = continuation
    }

    func give(_ answer: Answer?) {
        continuation?.resume(returning: answer)
        continuation = nil
        ending.map(NotificationCenter.default.removeObserver)
        ending = nil
    }

    /// Answers `nil` once `scene` goes too: a caller may hold its window, and so what asks, past it.
    func endWith(_ scene: UIScene) {
        ending = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification, object: scene, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.give(nil)
            }
        }
    }

    isolated deinit {
        give(nil)
    }
}
