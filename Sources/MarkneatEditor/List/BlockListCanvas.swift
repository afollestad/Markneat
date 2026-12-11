import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The list's document view: it holds the mounted block views and draws their container chrome (quote bars and list
/// markers) beside them, so a quote's bar runs unbroken through the gaps between its blocks, and the list's selection
/// behind them (`SelectionOverlay`), holding the keyboard for it.
final class BlockListCanvas: NSView, NSUserInterfaceValidations, MarkdownEditorActions {
    weak var list: BlockListView?
    var chrome: [BlockChrome] = [] {
        didSet {
            if chrome != oldValue {
                needsDisplay = true
            }
        }
    }
    var highlight: SelectionHighlight = .none {
        didSet {
            if highlight != oldValue {
                for rect in oldValue.rects + highlight.rects {
                    setNeedsDisplay(rect.insetBy(dx: -1, dy: -1))
                }
            }
        }
    }
    /// Incremental search's matches on screen, outlined as the finder outlines them in a text view.
    var findHighlights: [NSRect] = [] {
        didSet {
            if findHighlights != oldValue {
                for rect in oldValue + findHighlights {
                    setNeedsDisplay(rect.insetBy(dx: -4, dy: -4))
                }
            }
        }
    }
    /// The handle of the block under the pointer (`BlockListView+Moves.swift`).
    var handle: BlockHandle? {
        didSet {
            if handle != oldValue {
                for rect in [oldValue?.rect, handle?.rect].compactMap(\.self) {
                    setNeedsDisplay(rect.insetBy(dx: -2, dy: -2))
                }
                if handle?.rect != oldValue?.rect {
                    window?.invalidateCursorRects(for: self)
                }
            }
        }
    }
    /// The blocks a handle is dragging, and the line where they'd drop.
    var draggedUnit: MoveUnit?
    var dropIndicator: NSRect? {
        didSet {
            if dropIndicator != oldValue {
                for rect in [oldValue, dropIndicator].compactMap(\.self) {
                    setNeedsDisplay(rect.insetBy(dx: -6, dy: -6))
                }
            }
        }
    }
    /// Where the pointer is over the canvas, in the window, so the handle follows the blocks as they scroll under it.
    var pointerInWindow: NSPoint?
    /// The key event being handled, whose modifiers a key over the list's selection hands on to the caret's block with
    /// its command (`TextBlockView.doCommand(by:modifiers:)`).
    private(set) var keyEvent: NSEvent?
    var hoverArea: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The document takes the keyboard when clicked, so the scroll keys move through it.
    override var acceptsFirstResponder: Bool { true }

    /// A click below the last block puts the caret there (`BlockListView.clickedBelowLastBlock()`); anywhere else,
    /// as in a block that doesn't take typing, starts a selection from the nearest place (`trackSelection`), or takes
    /// the keyboard for scrolling unless a block has it.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let list else {
            return
        }
        // The handle under the press, even with no move before it to show one (the click that made the window key).
        list.updateHandle(at: point)
        if let handle, handle.rect.insetBy(dx: -2, dy: -2).contains(point) {
            list.trackHandle(from: event, leaf: handle.leaf)
            return
        }
        if list.isEditable, let box = checkbox(at: point) {
            list.toggleTask(atLeaf: box.leaf, depth: box.depth)
            return
        }
        if list.isEditable, point.y > list.contentBottom, !event.modifierFlags.contains(.shift) {
            list.clickedBelowLastBlock()
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        // A repeat press keeps the caret the first one placed: taken by the canvas, typing would go nowhere.
        let keepsCaret = event.clickCount > 1 && modifiers.isEmpty && (window?.firstResponder as? TextBlockView)?.list === list
        if event.clickCount == 1, modifiers.isEmpty, list.document != nil {
            list.trackSelection(from: event, extending: event.modifierFlags.contains(.shift))
        } else if !keepsCaret {
            window?.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        list?.closeLinkCard()
        list?.closeSlashMenu()
        list?.keyboardWillMove(to: self)
        highlightNeedsDisplay()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        highlightNeedsDisplay()
        return super.resignFirstResponder()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // The highlight follows the window's key state: dimmed while the window isn't key.
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        guard let window else {
            return
        }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowKeyStateChanged), name: name, object: window)
        }
    }

    @objc private func windowKeyStateChanged(_ notification: Notification) {
        highlightNeedsDisplay()
        if notification.name == NSWindow.didResignKeyNotification {
            // A changed value left in a header input holds the file's saves until it lands (`frontMatterHoldsValue`).
            list?.commitFrontMatterValue()
        }
    }

    private func highlightNeedsDisplay() {
        for rect in highlight.rects {
            setNeedsDisplay(rect.insetBy(dx: -1, dy: -1))
        }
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
        list?.validateUndo(item) ?? list?.validateEditItem(item, inBlock: false) ?? true
    }

    @objc func copy(_ sender: Any?) {
        list?.copySelection()
    }

    @objc func cut(_ sender: Any?) {
        list?.cutSelection()
    }

    @objc func paste(_ sender: Any?) {
        list?.paste(asPlainText: false)
    }

    @objc func pasteAsPlainText(_ sender: Any?) {
        list?.paste(asPlainText: true)
    }

    @objc func pasteAsRichText(_ sender: Any?) {
        list?.paste(asPlainText: false)
    }

    @objc func delete(_ sender: Any?) {
        list?.deleteSelected()
    }

    func selectBlock(_ sender: Any?) {
        list?.selectBlock()
    }

    func duplicate(_ sender: Any?) {
        list?.duplicateBlocks()
    }

    func indentListItem(_ sender: Any?) {
        list?.shiftSelectedItems(outward: false)
    }

    func outdentListItem(_ sender: Any?) {
        list?.shiftSelectedItems(outward: true)
    }

    func moveBlockUp(_ sender: Any?) {
        list?.moveBlock(down: false)
    }

    func moveBlockDown(_ sender: Any?) {
        list?.moveBlock(down: true)
    }

    func exitCodeBlock(_ sender: Any?) {
        list?.exitCodeBlock()
    }

    func formatInline(_ sender: Any?) {
        list?.performFormatInline(sender)
    }

    func applyBlockStyle(_ sender: Any?) {
        list?.performBlockStyle(sender)
    }

    func insertBlock(_ sender: Any?) {
        list?.performInsert(sender)
    }

    func editLink(_ sender: Any?) {
        list?.editLink()
    }

    func tableCommand(_ sender: Any?) {
        list?.performTableCommand(sender)
    }

    /// While the canvas has the keyboard (a selection across blocks, whole blocks), its menu is the Format and Insert
    /// items, the clipboard's, and Writing Tools'.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard list?.selection != nil || list?.blockSelection != nil else {
            return nil
        }
        let menu = NSMenu()
        for item in list?.controller?.contextMenuItems?() ?? [] {
            menu.addItem(item)
        }
        if !menu.items.isEmpty {
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        list?.addWritingToolsItems(to: menu)
        return menu
    }

    override func selectAll(_ sender: Any?) {
        list?.selectAll()
    }

    override func performTextFinderAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    @objc func performFindPanelAction(_ sender: Any?) {
        list?.performFindAction(sender)
    }

    override func keyDown(with event: NSEvent) {
        keyEvent = event
        defer { keyEvent = nil }
        interpretKeyEvents([event])
    }

    /// Keys act on the list's selection while there is one (`performOnSelection`); otherwise they scroll.
    override func doCommand(by selector: Selector) {
        guard let list else {
            super.doCommand(by: selector)
            return
        }
        list.reportingSelectionChange(AccessibilityTextChange(command: selector)) {
            if !list.performOnSelection(selector) {
                super.doCommand(by: selector)
            }
        }
    }

    /// Typing replaces the list's selection. Otherwise Space pages down and ⇧Space up, as in other documents that don't
    /// take typing.
    override func insertText(_ insertString: Any) {
        guard let list else {
            insertTyped(insertString)
            return
        }
        list.reportingSelectionChange(.edit) {
            insertTyped(insertString)
        }
    }

    private func insertTyped(_ insertString: Any) {
        // Keypad Enter with modifiers no key binding names (⇧) arrives as its character, U+0003: it's Return, as in a block.
        if (insertString as? String) == "\u{3}" {
            doCommand(by: #selector(NSResponder.insertNewline(_:)))
            return
        }
        if let list, list.selection?.isEmpty == false {
            let text = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
            list.typeOverSelection(text, event: NSApp.currentEvent)
            return
        }
        guard (insertString as? String) == " ", list?.blockSelection == nil else {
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
    override func scrollToBeginningOfDocument(_ sender: Any?) { scroll(to: -.greatestFiniteMagnitude) }
    override func moveToBeginningOfDocument(_ sender: Any?) { scroll(to: -.greatestFiniteMagnitude) }
    override func scrollToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }
    override func moveToEndOfDocument(_ sender: Any?) { scroll(to: .greatestFiniteMagnitude) }

    /// A page is the visible height less a line, so the line at the edge stays in view, as AppKit's own paging does.
    private func scroll(byPages pages: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        let shown = clip.bounds.height - clip.contentInsets.top
        scroll(to: clip.bounds.minY + pages * max(shown - list.theme.pointsPerEm * 1.5, list.theme.pointsPerEm))
    }

    private func scroll(byLines lines: CGFloat) {
        guard let clip = enclosingScrollView?.contentView, let list else {
            return
        }
        scroll(to: clip.bounds.minY + lines * list.theme.pointsPerEm * 3)
    }

    private func scroll(to position: CGFloat) {
        guard let list else {
            return
        }
        let clip = list.contentView
        let limits = list.scrollLimits
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(position, limits.lower), limits.upper)))
        list.reflectScrolledClipView(clip)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let list else {
            return
        }
        drawHighlight(in: dirtyRect)
        drawFindHighlights(in: dirtyRect)
        drawHandle(in: dirtyRect)
        if let dropIndicator, dropIndicator.insetBy(dx: -6, dy: -6).intersects(dirtyRect) {
            drawDropIndicator(dropIndicator, accent: list.theme.accent)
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
            case let .checkbox(rect, checked, _, _):
                if rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
                    drawCheckbox(rect, checked: checked, accent: list.theme.accent)
                }
            }
        }
    }
}

extension BlockListCanvas {
    /// A rounded box, outlined, or filled with the accent and checked.
    fileprivate func drawCheckbox(_ rect: NSRect, checked: Bool, accent: NSColor) {
        let radius = (rect.width * 0.24).rounded()
        let box = NSBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), xRadius: radius, yRadius: radius)
        guard checked else {
            NSColor.secondaryLabelColor.setStroke()
            box.lineWidth = 1.5
            box.stroke()
            return
        }
        accent.setFill()
        box.fill()
        let check = NSBezierPath()
        check.move(to: NSPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.52))
        check.line(to: NSPoint(x: rect.minX + rect.width * 0.43, y: rect.minY + rect.height * 0.69))
        check.line(to: NSPoint(x: rect.minX + rect.width * 0.75, y: rect.minY + rect.height * 0.32))
        check.lineWidth = max(rect.width * 0.12, 1.5)
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        NSColor.white.setStroke()
        check.stroke()
    }

    /// The task box at `point`, with a little room around it: the item it checks.
    func checkbox(at point: NSPoint) -> (leaf: Int, depth: Int)? {
        for item in chrome {
            if case let .checkbox(rect, _, leaf, depth) = item, rect.insetBy(dx: -3, dy: -3).contains(point) {
                return (leaf, depth)
            }
        }
        return nil
    }
}

extension BlockListCanvas {
    /// The selection, behind the blocks, as a text view draws its own: emphasized while the key window's canvas has the keyboard.
    fileprivate func drawHighlight(in dirtyRect: NSRect) {
        let isActive = window?.isKeyWindow == true && window?.firstResponder === self
        switch highlight {
        case .none:
            break
        case .text(let rects):
            SelectionOverlay.textColor(isActive: isActive).setFill()
            for rect in rects where rect.intersects(dirtyRect) {
                NSBezierPath(rect: rect).fill()
            }
        case .blocks(let rect):
            guard rect.intersects(dirtyRect), let list else {
                return
            }
            SelectionOverlay.blockColor(isActive: isActive).setFill()
            let radius = (list.theme.pointsPerEm * 0.4).rounded()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        }
    }
}

extension BlockListCanvas {
    /// Each match outlined, as a text view outlines incremental search's matches: the finder's own highlight is a yellow
    /// fill, which dark mode's light text can't be read on.
    fileprivate func drawFindHighlights(in dirtyRect: NSRect) {
        guard !findHighlights.isEmpty else {
            return
        }
        NSColor.labelColor.withAlphaComponent(0.8).setStroke()
        for rect in findHighlights where rect.insetBy(dx: -4, dy: -4).intersects(dirtyRect) {
            let outline = NSBezierPath(roundedRect: rect.insetBy(dx: -1.5, dy: 0.5), xRadius: 3, yRadius: 3)
            outline.lineWidth = 1.5
            outline.stroke()
        }
    }
}

/// What the canvas highlights: the list's text selection, or its selected blocks.
enum SelectionHighlight: Equatable {
    case none
    case text([NSRect])
    case blocks(NSRect)

    var rects: [NSRect] {
        switch self {
        case .none: []
        case .text(let rects): rects
        case .blocks(let rect): [rect]
        }
    }
}

/// One piece of container chrome, in canvas coordinates.
enum BlockChrome: Equatable {
    case quoteBar(NSRect)
    /// A list marker, drawn to end at `trailing` with its baseline on the item's first line.
    case marker(String, trailing: CGFloat, baseline: CGFloat)
    /// A task item's box, which a click checks or unchecks: the item at `depth` in leaf `leaf`'s path.
    case checkbox(NSRect, checked: Bool, leaf: Int, depth: Int)
}
