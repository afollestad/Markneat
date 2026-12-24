import AppKit
import Testing

@testable import MarkneatEditor

/// Something held over the window at `draggingLocation`.
final class Drag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingLocation: NSPoint
    let draggingSource: Any?
    let draggingSourceOperationMask: NSDragOperation
    let draggingSequenceNumber = 1
    let draggingDestinationWindow: NSWindow? = nil
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    /// `file`, as Finder drags it.
    init(of file: URL, at location: NSPoint) {
        draggingLocation = location
        draggingSource = nil
        draggingSourceOperationMask = [.copy, .link, .generic, .move]
        draggingPasteboard.writeObjects([file as NSURL])
        // `NSURL` writes its address as text too, which Finder doesn't.
        let address = draggingPasteboard.data(forType: .fileURL)
        draggingPasteboard.declareTypes([.fileURL], owner: nil)
        draggingPasteboard.setData(address, forType: .fileURL)
    }

    /// `text`, and what else its app puts beside it, from another app.
    init(of text: String, beside others: [NSPasteboard.PasteboardType: Data] = [:], at location: NSPoint) {
        draggingLocation = location
        draggingSource = nil
        draggingSourceOperationMask = [.copy, .generic]
        draggingPasteboard.declareTypes([.string] + others.keys, owner: nil)
        draggingPasteboard.setString(text, forType: .string)
        for (type, data) in others {
            draggingPasteboard.setData(data, forType: type)
        }
    }

    /// What's selected in `block`, as a text view drags it: to move, or with Option held, to copy.
    init(of block: TextBlockView, copying: Bool, at location: NSPoint) {
        draggingLocation = location
        draggingSource = block
        draggingSourceOperationMask = copying ? .copy : [.copy, .generic]
        super.init()
        _ = block.writeSelection(to: draggingPasteboard, types: block.writablePasteboardTypes)
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}

    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}

    func resetSpringLoading() {}
}

extension EditorWindowTests.Editing {
    func block(_ leaf: Int) throws -> TextBlockView {
        try #require(list.engine.mounted.values.first { $0.leaf == leaf }?.view as? TextBlockView)
    }

    /// Where `offset` of `block`'s text shows, in the window.
    func point(at offset: Int, in block: TextBlockView) -> NSPoint {
        let place = block.firstRect(forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil)
        return window.convertPoint(fromScreen: CGPoint(x: place.minX, y: place.midY))
    }

    /// Takes `drag` over `block` and lets go, as AppKit does. Returns what the block said it would do; nothing when it
    /// wouldn't have it.
    func drop(_ drag: Drag, on block: TextBlockView) -> NSDragOperation {
        defer { drag.draggingPasteboard.releaseGlobally() }
        let operation = block.draggingEntered(drag)
        guard !operation.isEmpty, block.prepareForDragOperation(drag), block.performDragOperation(drag) else {
            block.draggingExited(drag)
            return []
        }
        block.concludeDragOperation(drag)
        return operation
    }
}
