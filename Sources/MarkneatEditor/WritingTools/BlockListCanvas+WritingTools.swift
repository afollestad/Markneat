import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Where system UI for the selection goes (Writing Tools' panel, the context menu's keyboard shortcut): beside its
/// lines on screen. Without it, AppKit puts it against the middle of the canvas, far from the text.
extension BlockListCanvas: NSViewContentSelectionInfo {
    var selectionAnchorRect: NSRect {
        guard let list, let rect = list.canvasRect(for: list.accessibilitySelectedRange()) else {
            return .null
        }
        // A selection running off screen: the part that shows.
        let shown = rect.intersection(visibleRect)
        return shown.isEmpty ? rect : shown
    }
}

/// The canvas is the view Writing Tools works in (`WritingToolsSession`), whichever block has the keyboard.
extension BlockListCanvas {
    /// Writing Tools asks its coordinator's view whether its text can change, as it asks a text view. A view that can't
    /// say gets results only to copy, in a panel beside the window, rather than changed in its text.
    @objc var isEditable: Bool {
        list?.isEditable ?? false
    }

    /// AppKit's own route, which starts the coordinator of the view with the keyboard; a view's own does nothing.
    override func showWritingTools(_ sender: Any?) {
        NSApp.showWritingTools(sender)
    }
}

extension BlockListView {
    /// Whether the document's Writing Tools run: while it can be edited and may be read, on a Mac that has them.
    var offersWritingTools: Bool {
        canvas.writingToolsCoordinator.map { $0.behavior != NSWritingToolsBehavior.none } ?? false
    }

    /// Adds Writing Tools' items to the end of `menu`, unless AppKit's own are there already.
    func addWritingToolsItems(to menu: NSMenu) {
        let action = #selector(NSResponder.showWritingTools(_:))
        let offered = menu.items.contains { $0.action == action || $0.submenu?.items.contains { $0.action == action } == true }
        guard offersWritingTools, !offered else {
            return
        }
        if menu.items.last?.isSeparatorItem == false {
            menu.addItem(.separator())
        }
        for item in NSMenuItem.writingToolsItems {
            menu.addItem(item)
        }
    }

    /// Whether a right-click on `view` falls inside what the list has selected: its selection across blocks, or its
    /// whole blocks.
    func selectionHolds(_ event: NSEvent, in view: TextBlockView) -> Bool {
        guard let item = engine.item(of: view) else {
            return false
        }
        let leafIndex = engine.index.leaf(ofItem: item)
        if let blockSelection = engine.blockSelection {
            return blockSelection.range.contains(leafIndex)
        }
        guard let selection = engine.selection, !selection.isEmpty else {
            return false
        }
        let offset = view.characterIndex(under: event).map { engine.modelOffset($0, in: view) } ?? 0
        let position = DocumentPosition(index: leafIndex, offset: offset)
        return selection.start <= position && position <= selection.end
    }
}
