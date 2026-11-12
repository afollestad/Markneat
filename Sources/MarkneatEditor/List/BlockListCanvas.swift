import AppKit

/// The list's document view: it holds the mounted block views and draws their container chrome (quote bars and list
/// markers) beside them, so a quote's bar runs unbroken through the gaps between its blocks.
final class BlockListCanvas: NSView, NSUserInterfaceValidations {
    weak var list: BlockListView?
    var chrome: [BlockChrome] = [] {
        didSet {
            if chrome != oldValue {
                needsDisplay = true
            }
        }
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The document takes the keyboard when clicked, so the scroll keys move through it.
    override var acceptsFirstResponder: Bool { true }

    /// A click below the last block puts the caret there (`BlockListView.clickedBelowLastBlock()`); anywhere else the
    /// canvas takes the keyboard, for scrolling.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let list, list.isEditable, point.y > list.contentBottom {
            list.clickedBelowLastBlock()
            return
        }
        window?.makeFirstResponder(self)
    }

    /// The document's undo, for Edit ▸ Undo while the canvas has the keyboard.
    override var undoManager: UndoManager? {
        list?.controller?.undoManager ?? super.undoManager
    }

    @objc func undo(_ sender: Any?) {
        list?.undo()
    }

    @objc func redo(_ sender: Any?) {
        list?.redo()
    }

    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        list?.validateUndo(item) ?? true
    }

    override func keyDown(with event: NSEvent) {
        interpretKeyEvents([event])
    }

    /// Space pages down and ⇧Space up, as in other documents that don't take typing.
    override func insertText(_ insertString: Any) {
        guard (insertString as? String) == " " else {
            NSSound.beep()
            return
        }
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            scrollPageUp(nil)
        } else {
            scrollPageDown(nil)
        }
    }

    /// Tab and ⇧Tab move on to the next control, as they do from any view that doesn't take text.
    override func insertTab(_ sender: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_ sender: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func scrollPageDown(_ sender: Any?) { scroll(byPages: 1) }
    override func scrollPageUp(_ sender: Any?) { scroll(byPages: -1) }
    override func pageDown(_ sender: Any?) { scroll(byPages: 1) }
    override func pageUp(_ sender: Any?) { scroll(byPages: -1) }
    override func moveDown(_ sender: Any?) { scroll(byLines: 1) }
    override func moveUp(_ sender: Any?) { scroll(byLines: -1) }
    override func scrollLineDown(_ sender: Any?) { scroll(byLines: 1) }
    override func scrollLineUp(_ sender: Any?) { scroll(byLines: -1) }
    override func scrollToBeginningOfDocument(_ sender: Any?) { scroll(to: 0) }
    override func moveToBeginningOfDocument(_ sender: Any?) { scroll(to: 0) }
    override func scrollToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }
    override func moveToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }

    /// A page is the visible height less a line, so the line at the edge stays in view, as AppKit's own paging does.
    private func scroll(byPages pages: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        scroll(to: clip.bounds.minY + pages * max(clip.bounds.height - list.theme.pointsPerEm * 1.5, list.theme.pointsPerEm))
    }

    private func scroll(byLines lines: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        scroll(to: clip.bounds.minY + lines * list.theme.pointsPerEm * 3)
    }

    private func scroll(to position: CGFloat) {
        guard let scrollView = enclosingScrollView else {
            return
        }
        let clip = scrollView.contentView
        let limit = max(frame.height - clip.bounds.height, 0)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(position, 0), limit)))
        scrollView.reflectScrolledClipView(clip)
    }

    /// The blocks on screen in document order, as VoiceOver should read them, rather than in the order views were made.
    override func accessibilityChildren() -> [Any]? {
        list?.mounted.sorted { $0.key < $1.key }.map(\.value.view)
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let list else {
            return
        }
        let markerFont = list.theme.bodyFont
        for item in chrome {
            switch item {
            case .quoteBar(let rect):
                guard rect.intersects(dirtyRect) else {
                    continue
                }
                NSColor.tertiaryLabelColor.setFill()
                NSBezierPath(roundedRect: rect, xRadius: rect.width / 2, yRadius: rect.width / 2).fill()
            case let .marker(text, trailing, baseline):
                let attributes: [NSAttributedString.Key: Any] = [.font: markerFont, .foregroundColor: NSColor.secondaryLabelColor]
                let string = text as NSString
                let size = string.size(withAttributes: attributes)
                let origin = NSPoint(x: trailing - size.width, y: baseline - markerFont.ascender)
                guard NSRect(origin: origin, size: size).intersects(dirtyRect) else {
                    continue
                }
                string.draw(at: origin, withAttributes: attributes)
            }
        }
    }
}

/// One piece of container chrome, in canvas coordinates.
enum BlockChrome: Equatable {
    case quoteBar(NSRect)
    /// A list marker, drawn to end at `trailing` with its baseline on the item's first line.
    case marker(String, trailing: CGFloat, baseline: CGFloat)
}
