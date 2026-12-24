import MarkneatEditorCore
import PhotosUI
import UIKit

/// Hands on what a document or photo picker picks, once.
final class PickerDelegate: NSObject, UIDocumentPickerDelegate, PHPickerViewControllerDelegate {
    var finish: ((ChosenImages) -> Void)?
    private var ending: (any NSObjectProtocol)?

    /// Picks nothing once `scene` goes: its picker goes with it without a word.
    func endWith(_ scene: UIScene) {
        ending = NotificationCenter.default.addObserver(forName: UIScene.didDisconnectNotification, object: scene, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.cancel()
            }
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        give(ChosenImages(files: urls))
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
            let chosen = await images.chosen()
            // Its scene went while they loaded, and no one waits for them.
            if finish == nil {
                ImageIntake.letGo(chosen.copies)
            }
            give(chosen)
        }
    }

    func cancel() {
        give(ChosenImages(files: []))
    }

    private func give(_ picked: ChosenImages) {
        ending.map(NotificationCenter.default.removeObserver)
        ending = nil
        finish?(picked)
        finish = nil
    }
}
