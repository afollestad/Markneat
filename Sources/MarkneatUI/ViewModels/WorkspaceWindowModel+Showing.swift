import MarkneatAppCore
import MarkneatKit
import Observation

/// A note that crashes or freezes the app as it shows, as with an image macOS can't take, does so once, not at every
/// launch (`WorkspaceViewState.isOpening`).
extension WorkspaceWindowModel {
    func startShowing(_ document: OpenDocument) {
        document.start()
        if !services.lifecycle.isInBackground {
            awaitShowing(document)
        }
    }

    /// The app comes to the front, where a note opened behind it is drawn first.
    func showAgain() {
        if isActive, let openFile, let document {
            services.workspaceState.fileOpened(openFile, isOpening: true, in: workspace)
            awaitShowing(document)
        }
    }

    /// Waits on the main actor, which a note that freezes the app as it's laid out or drawn never gives back.
    private func awaitShowing(_ document: OpenDocument) {
        let delay = services.noteShowingDelay
        // One the app was suspended over would end at once.
        noteShowing?.cancel()
        noteShowing = Task { [weak self, weak document] in
            let phases = Observations { [weak session = document?.session] in session?.phase }
            for await phase in phases where phase != .loading {
                break
            }
            try? await Task.sleep(for: delay)
            if !Task.isCancelled, let self, let document, self.document === document {
                openFileShown()
            }
        }
    }

    /// Also as the app leaves the front or quits, and as the window closes: the app still answers. With no note open, the one
    /// passed over as the window opened stays marked.
    func openFileShown() {
        guard openFile != nil else {
            return
        }
        services.workspaceState.openFileShown(in: workspace)
    }
}
