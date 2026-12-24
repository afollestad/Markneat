import Foundation
import MarkneatEditorCore
import MarkneatKit

/// Images from the web in the open file, which load only once the person allows them for that file: a page can tell
/// when an image of its loads, so showing one tells its site the file was opened. And images pasted, dropped, or
/// inserted into it, whose copying shows its progress once it takes a while.
extension WorkspaceWindowModel {
    package var allowsRemoteImages: Bool {
        document?.allowsRemoteImages ?? false
    }

    /// Loads the open file's web images, now and whenever it opens again.
    package func allowRemoteImages() {
        guard let openFile else {
            return
        }
        services.workspaceState.allowRemoteImages(openFile, in: workspace)
        document?.allowsRemoteImages = true
    }

    /// Shows `progress`, images coming into the open file (or waiting their turn behind others), once they've taken
    /// `printProgressDelay` (a large file, one a cloud provider has to download first), where the person can stop them
    /// (`cancelImageImport()`).
    func importingImages(_ progress: ImageImportProgress) {
        imageImports.append(progress)
        progress.onFinish = { [weak self, weak progress] in
            guard let self else {
                return
            }
            imageImports.removeAll { $0 === progress || $0.isFinished }
            showDueImageImport()
        }
        let clock = services.clock
        Task { [weak self, weak progress] in
            guard (try? await clock.sleep(for: Self.printProgressDelay)) != nil, let self, let progress, !progress.isFinished else {
                return
            }
            dueImageImports.insert(ObjectIdentifier(progress))
            showDueImageImport()
        }
    }

    /// Shows the oldest import that has taken long enough, if any, in place of one that has ended.
    private func showDueImageImport() {
        dueImageImports.formIntersection(imageImports.map(ObjectIdentifier.init))
        imageImport = refusedImages > 0 ? nil : imageImports.first { dueImageImports.contains(ObjectIdentifier($0)) }
    }

    /// Says that `count` images, or a sketch, didn't go in the open file. Not as `error`, whose alert closes what's over
    /// the window, losing a sketch being drawn there. The sheet of images still coming in would take the notice with it, so
    /// that waits for it to be read.
    func imagesRefused(_ count: Int) {
        refusedImages += count
        guard refusedImages == count else {
            return
        }
        showDueImageImport()
        Task { [weak self, system = editor.system] in
            while let count = self?.refusedImages, count > 0 {
                await system.showNotice(
                    count == 1 ? "Couldn't Insert the Image" : "Couldn't Insert the Images",
                    detail: "Nothing was added to the note. Make sure the originals are still available, then try again.",
                    in: self?.hostWindow
                )
                self?.refusedImages -= count
            }
            self?.showDueImageImport()
        }
    }

    /// Stops every image coming into the open file, the one shown and those waiting their turn: one Cancel stops them
    /// all, as they're shown as one. Nothing goes in.
    package func cancelImageImport() {
        imageImports.forEach { $0.cancel() }
    }

    /// Stops every image coming into the open file and waits for them to end, as the file closes or the app quits:
    /// a copy cut off by quitting would leave part of a file in `assets`, and one that lands after the app saved its
    /// files would go unsaved.
    func stopImageImports() async {
        let imports = imageImports
        imports.forEach { $0.cancel() }
        for progress in imports {
            await progress.waitUntilFinished()
        }
    }
}
