import AppKit

/// The list's side of drags AppKit runs (`SidebarDragController+NativeDrags.swift`). AppKit asks again while the pointer
/// rests, which keeps the list scrolling near its edges.
extension SidebarDragMonitorView {
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        nativeDragMoved(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        nativeDragMoved(sender)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        nativeDragEnded()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        nativeDragEnded()
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let dropped = drag?.nativeDragDropped(nativeDrag(sender)) ?? false
        nativeDragEnded()
        return dropped
    }

    private func nativeDragMoved(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let drag else {
            return []
        }
        let operation = drag.nativeDragMoved(nativeDrag(sender))
        // One that can't go here shows nothing, and scrolls nothing.
        pointerLocation = drag.nativeDragScrolls ? convert(sender.draggingLocation, from: nil) : nil
        updateAutoscroll()
        return operation
    }

    private func nativeDragEnded() {
        drag?.nativeDragEnded()
        // Not while the list's own drag scrolls it, but once that's handed off too.
        if state.session == nil {
            pointerLocation = nil
            stopAutoscroll()
        }
    }

    private func nativeDrag(_ sender: any NSDraggingInfo) -> SidebarNativeDrag {
        SidebarNativeDrag(
            sequence: sender.draggingSequenceNumber,
            payload: { [pasteboard = sender.draggingPasteboard] in SidebarPasteboard.payload(on: pasteboard) },
            location: convert(sender.draggingLocation, from: nil),
            allowed: sender.draggingSourceOperationMask
        )
    }
}
