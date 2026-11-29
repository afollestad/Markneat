import AppKit

/// The list's drag once it leaves the list: AppKit's session from there, carrying the item's file, which Finder and
/// other apps take, and the item, which a sidebar of this run reads back (`SidebarPasteboard`). Its source offers a move
/// and a copy, and the destination picks by its rules and the keys held, as Finder's own drags let it.
extension SidebarDragMonitorView: NSDraggingSource {
    /// Starts AppKit's session for `handOff` from `event`, the drag that left the list, the item's icon and name under
    /// the pointer.
    func beginDragOut(_ handOff: SidebarHandOff, at location: CGPoint, with event: NSEvent) {
        stopAutoscroll()
        pointerLocation = nil
        let image = SidebarDragImage.make(for: handOff.url)
        let item = NSDraggingItem(pasteboardWriter: SidebarPasteboard.item(for: handOff))
        let origin = CGPoint(x: location.x - SidebarDragImage.iconSize / 2, y: location.y - image.size.height / 2)
        item.setDraggingFrame(CGRect(origin: origin, size: image.size), contents: image)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        // It would slide back to where it left the list, which is nowhere the item is.
        session.animatesToStartingPositionsOnCancelOrFail = false
        dragOut = (handOff, session)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // One that ends late, after a release the monitor saw ended it and another drag began, ends nothing.
        guard let dragOut, dragOut.session === session else {
            return
        }
        self.dragOut = nil
        drag?.handOffEnded(dragOut.handOff, operation: operation)
    }
}

/// What a drag out of the list shows under the pointer: the item's icon and name, as Finder's own drags do.
enum SidebarDragImage {
    static let iconSize: CGFloat = 16
    private static let gap: CGFloat = 4
    private static let maxNameWidth: CGFloat = 240

    static func make(for url: URL) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.labelColor
        ]
        let name = NSAttributedString(string: url.lastPathComponent, attributes: attributes)
        let nameSize = name.size()
        let nameWidth = min(ceil(nameSize.width), maxNameWidth)
        let size = CGSize(width: iconSize + gap + nameWidth, height: max(iconSize, ceil(nameSize.height)))
        return NSImage(size: size, flipped: false) { _ in
            icon.draw(in: CGRect(x: 0, y: (size.height - iconSize) / 2, width: iconSize, height: iconSize))
            name.draw(
                with: CGRect(x: iconSize + gap, y: (size.height - ceil(nameSize.height)) / 2, width: nameWidth, height: ceil(nameSize.height)),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            )
            return true
        }
    }
}
