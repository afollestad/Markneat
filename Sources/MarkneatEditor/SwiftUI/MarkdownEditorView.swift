import AppKit
import MarkneatKit
import SwiftUI

/// The app's handle on the rendered view: it remembers the place in the document while the view is off screen, as when
/// source mode replaces it, so coming back returns to the same block.
@MainActor
public final class EditorController {
    weak var listView: BlockListView?
    /// The leaf at the top of the last view shown, and how far into it that view was scrolled.
    private var place: (leaf: Int, offset: Double)?
    /// The view takes the keyboard once it's in a window.
    private var pendingFocus = false

    public init() {}

    func attach(_ view: BlockListView) {
        listView = view
        view.controller = self
        applyPendingFocus()
    }

    /// Gives the rendered view the keyboard, now or once it's on screen, as when it takes over from source mode, but only
    /// if nothing else has it then: the sidebar keeps the keyboard it had, and a request made for a view that never
    /// appeared doesn't take it from whatever has it by the time one does.
    public func focus() {
        pendingFocus = true
        applyPendingFocus()
    }

    /// Something else holding the keyboard when the view arrives may be on its way out: SwiftUI adds the new view
    /// before it removes the one it replaces, so the outgoing source editor still has it. One more look, once that
    /// update is done, tells it from the sidebar or a field that keeps it.
    func applyPendingFocus(lookingAgain: Bool = true) {
        guard pendingFocus, let view = listView, let window = view.window else {
            return
        }
        guard window.firstResponder == nil || window.firstResponder === window else {
            if lookingAgain {
                Task { @MainActor [weak self] in
                    self?.applyPendingFocus(lookingAgain: false)
                }
            } else {
                pendingFocus = false
            }
            return
        }
        pendingFocus = false
        window.makeFirstResponder(view.canvas)
    }

    func detach(_ view: BlockListView) {
        guard listView === view else {
            return
        }
        place = view.topPlace()
        listView = nil
    }

    /// Scrolls to where this controller's file was last shown, or to its top when it hasn't been.
    func restorePlace(in view: BlockListView) {
        view.scroll(toLeaf: place?.leaf ?? 0, offset: place?.offset ?? 0)
    }
}

/// The rendered document in SwiftUI: `BlockListView` over `document`, re-shown whenever `generation` changes.
public struct MarkdownEditorView: NSViewRepresentable {
    let document: MarkdownDocument?
    /// Changes whenever `document` does; the document itself isn't compared, which would cost as much as it's large.
    let generation: Int
    let theme: EditorTheme
    let controller: EditorController

    public init(document: MarkdownDocument?, generation: Int, theme: EditorTheme, controller: EditorController) {
        self.document = document
        self.generation = generation
        self.theme = theme
        self.controller = controller
    }

    public func makeNSView(context: Context) -> BlockListView {
        let view = BlockListView(theme: theme)
        view.setDocument(document)
        context.coordinator.generation = generation
        controller.attach(view)
        controller.restorePlace(in: view)
        return view
    }

    public func updateNSView(_ view: BlockListView, context: Context) {
        view.setTheme(theme)
        let coordinator = context.coordinator
        // Another controller is another file, whose generations count from the start again: a match means nothing.
        if coordinator.controller !== controller {
            coordinator.controller.detach(view)
            coordinator.controller = controller
            coordinator.generation = generation
            view.setDocument(document)
            controller.attach(view)
            controller.restorePlace(in: view)
        } else if coordinator.generation != generation {
            coordinator.generation = generation
            view.setDocument(document)
        }
        controller.attach(view)
    }

    public static func dismantleNSView(_ view: BlockListView, coordinator: Coordinator) {
        coordinator.controller.detach(view)
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    public final class Coordinator {
        var controller: EditorController
        var generation = 0

        init(controller: EditorController) {
            self.controller = controller
        }
    }
}
