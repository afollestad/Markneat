import AppKit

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

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
    /// The document takes the keyboard when clicked, so the scroll keys move through it.
    override var acceptsFirstResponder: Bool { true }

    /// A click below the last block puts the caret there (`BlockListView.clickedBelowLastBlock()`); anywhere else,
    /// as in a block that doesn't take typing, starts a selection from the nearest place (`trackSelection`), or takes
    /// the keyboard for scrolling.
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let list else {
            return
        }
        if list.isEditable, point.y > list.contentBottom, !event.modifierFlags.contains(.shift) {
            list.clickedBelowLastBlock()
            return
        }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control])
        if event.clickCount == 1, modifiers.isEmpty, list.document != nil {
            list.trackSelection(from: event, extending: event.modifierFlags.contains(.shift))
        } else {
            window?.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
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

    @objc private func windowKeyStateChanged() {
        highlightNeedsDisplay()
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
        interpretKeyEvents([event])
    }

    /// Keys act on the list's selection while there is one (`performOnSelection`); otherwise they scroll.
    override func doCommand(by selector: Selector) {
        if list?.performOnSelection(selector) == true {
            return
        }
        super.doCommand(by: selector)
    }

    /// Typing replaces the list's selection. Otherwise Space pages down and ⇧Space up, as in other documents that don't
    /// take typing.
    override func insertText(_ insertString: Any) {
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
        drawHighlight(in: dirtyRect)
        drawFindHighlights(in: dirtyRect)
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

extension BlockListCanvas {
    /// The selection, behind the blocks, as a text view draws its own: emphasized while the canvas has the keyboard in
    /// the key window.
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
}
