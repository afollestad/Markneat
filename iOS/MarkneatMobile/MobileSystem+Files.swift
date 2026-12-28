import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import QuickLook

extension MobileSystem {
    var previewsFiles: Bool { true }

    func openFile(_ url: URL, in window: PlatformWindow?) async {
        let name = url.lastPathComponent
        let progress = CopyProgress()
        let wait = OpeningWait("Opening “\(name)”…", in: window, system: self) { progress.cancel() }
        let problem: String
        do {
            let file = try await FileWork.onQueue { try LinkedFile.readable(url, progress: progress) }
            wait.end()
            guard !wait.isCancelled else {
                return
            }
            if QLPreviewController.canPreview(file as NSURL) {
                await preview(file, in: window)
                return
            }
            problem = "Markneat can't preview this kind of file."
        } catch {
            wait.end()
            guard !wait.isCancelled else {
                return
            }
            problem = error.localizedDescription
        }
        await showNotice("Couldn't Open “\(name)”", detail: problem, in: window)
    }

    private func preview(_ file: URL, in window: PlatformWindow?) async {
        // A wait that ended as it came up would take down a preview over it.
        guard let window = live(window), await sheetsClose(in: window) else {
            return
        }
        let preview = FilePreview(file)
        // As `drawSketch`'s canvas is: over the note, not in its place, and all VoiceOver reaches.
        preview.modalPresentationStyle = .overFullScreen
        preview.view.accessibilityViewIsModal = true
        present(preview, in: window)
    }
}

/// Quick Look on one file, and its own source: it holds that weakly.
final class FilePreview: QLPreviewController {
    private let file: URL

    init(_ file: URL) {
        self.file = file
        super.init(nibName: nil, bundle: nil)
        dataSource = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }
}

extension FilePreview: QLPreviewControllerDataSource {
    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> any QLPreviewItem {
        file as NSURL
    }
}
