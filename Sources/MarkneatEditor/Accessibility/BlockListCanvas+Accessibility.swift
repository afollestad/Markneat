import AppKit
import MarkneatKit

/// The rendered document as VoiceOver reads it: the canvas is one text area over the whole model's display text
/// (`DocumentText`, each block's text and a line break), and the block views are hidden from accessibility.
///
/// One element rather than one per block view: only the blocks near the screen have views, so VoiceOver reading view by
/// view would stop where they end, and would announce a new text area each time the caret crossed a block. AppKit
/// reports the canvas as focused while a block view has the keyboard (its unignored ancestor), so the caret, typing,
/// and selection read as one document; the canvas posts their notifications itself
/// (`BlockListView+AccessibilityNotices.swift`), since a hidden view's go nowhere.
extension BlockListCanvas {
    override func isAccessibilityElement() -> Bool {
        true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .textArea
    }

    /// Whatever else the canvas holds (an image's resize handles), but not the hidden block views, nor what's inside a
    /// code block's host, which would otherwise come up in their place.
    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews.filter { !($0 is TextBlockView || $0 is CodeBlockHost) })
    }

    /// VoiceOver moving its focus here gives the caret back to a block, as focus on a block's own text view did: the
    /// canvas holding the keyboard with nothing selected types nothing.
    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        if accessibilityFocused, !isAccessibilityFocused() {
            list?.takeKeyboardForAccessibility()
        }
    }

    override func isAccessibilityFocused() -> Bool {
        guard let responder = window?.firstResponder as? NSView else {
            return false
        }
        return responder.isDescendant(of: self) && list?.engine.frontMatterHeaderHasKeyboard != true
    }

    override func accessibilityValue() -> Any? {
        list?.accessibilityText() ?? ""
    }

    /// A value an assistive app or an automation sets (`BlockListView.setAccessibilityText(_:)`). Settable while the file
    /// is, as VoiceOver tells: it calls a text area it can't set "text", not "edit text".
    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        guard let string = (accessibilityValue as? String) ?? (accessibilityValue as? NSAttributedString)?.string else {
            return
        }
        list?.setAccessibilityText(string)
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) {
            return list?.isEditable ?? false
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func accessibilityNumberOfCharacters() -> Int {
        list?.accessibleText?.length ?? 0
    }

    override func accessibilitySelectedTextRange() -> NSRange {
        list?.accessibilitySelectedRange() ?? NSRange(location: 0, length: 0)
    }

    override func accessibilitySelectedTextRanges() -> [NSValue]? {
        [NSValue(range: accessibilitySelectedTextRange())]
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        list?.selectAccessibilityRange(range)
    }

    override func setAccessibilitySelectedTextRanges(_ ranges: [NSValue]?) {
        if let range = ranges?.first?.rangeValue {
            list?.selectAccessibilityRange(range)
        }
    }

    override func accessibilitySelectedText() -> String? {
        guard let list, let text = list.accessibleText else {
            return nil
        }
        return text.string(in: Range(list.accessibilitySelectedRange()) ?? 0..<0)
    }

    /// Text an assistive app inserts (VoiceOver's) goes in as typed over the selection.
    override func setAccessibilitySelectedText(_ string: String?) {
        _ = list?.insertOverSelection(string ?? "")
    }

    override func accessibilityVisibleCharacterRange() -> NSRange {
        list?.visibleFindRanges().first?.rangeValue ?? NSRange(location: 0, length: 0)
    }

    override func accessibilityInsertionPointLineNumber() -> Int {
        guard let list else {
            return 0
        }
        let caret = (window?.firstResponder as? TextBlockView).flatMap { $0.isDescendant(of: self) ? $0 : nil }
        // At the end of a segment the block goes on past, the caret shows on that segment's last line whatever its affinity.
        let atSegmentEnd = caret.map { view in
            view.selectedRange().location == (view.string as NSString).length
                && list.engine.item(of: view).flatMap { list.engine.segmentItem(beside: $0, forward: true) } != nil
        } ?? false
        let upstream = (caret?.selectionAffinity == .upstream || atSegmentEnd) && caret?.selectedRange().length == 0
        return list.accessibilityLine(containing: list.accessibilityInsertionPoint(), upstream: upstream) ?? 0
    }

    override func accessibilityLine(for index: Int) -> Int {
        list?.accessibilityLine(containing: index) ?? 0
    }

    override func accessibilityRange(forLine line: Int) -> NSRange {
        guard let range = list?.accessibilityRange(ofLine: line) else {
            return NSRange(location: NSNotFound, length: 0)
        }
        return NSRange(range)
    }

    override func accessibilityString(for range: NSRange) -> String? {
        reportReading()
        guard let text = list?.accessibleText, let range = Range(range) else {
            return nil
        }
        return text.string(in: range)
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        reportReading()
        return list?.accessibilityAttributedText(in: range)
    }

    /// Every VoiceOver command that reads or moves asks for text by range, and Read All does for each sentence; left still,
    /// it asks for nothing. Other apps ask with nobody reading.
    private func reportReading() {
        if let list, list.isVoiceOverOn() {
            list.controller?.onVoiceOverRead?()
        }
    }

    override func accessibilityRange(for index: Int) -> NSRange {
        list?.accessibilityCharacterRange(at: index) ?? NSRange(location: NSNotFound, length: 0)
    }

    override func accessibilityStyleRange(for index: Int) -> NSRange {
        list?.accessibilityStyleRange(at: index) ?? NSRange(location: NSNotFound, length: 0)
    }

    override func accessibilityRange(for point: NSPoint) -> NSRange {
        list?.accessibilityRange(atScreenPoint: point) ?? NSRange(location: NSNotFound, length: 0)
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        list?.accessibilityScreenFrame(for: range) ?? .zero
    }

    override func accessibilityCustomRotors() -> [NSAccessibilityCustomRotor] {
        list.map { [$0.headingsRotor] } ?? []
    }

    /// VoiceOver's Show Menu: the context menu at the caret's block, as a right-click there shows it, or the canvas's for
    /// a selection across blocks, beside it (`selectionAnchorRect`). The hidden block views can't take the action. With
    /// neither (the keyboard elsewhere, a read-only file's), no menu shows, and VoiceOver is told so.
    override func accessibilityPerformShowMenu() -> Bool {
        if let view = window?.firstResponder as? TextBlockView, view.isDescendant(of: self) {
            view.showContextMenuForSelection(nil)
            return true
        }
        guard window?.firstResponder === self, list?.engine.selection != nil || list?.engine.blockSelection != nil else {
            return false
        }
        showContextMenuForSelection(nil)
        return true
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        list?.engine.caretActions().map { NSAccessibilityCustomAction(name: $0.name, handler: $0.perform) }
    }
}

/// A block's view is part of the canvas's text (`BlockListCanvas+Accessibility.swift`), not an element of its own.
extension TextBlockView {
    override func isAccessibilityElement() -> Bool {
        false
    }
}

/// A code block's or table row's host is part of the canvas's text too, scroller and all.
extension CodeBlockHost {
    override func isAccessibilityElement() -> Bool {
        false
    }

    override func accessibilityChildren() -> [Any]? {
        []
    }
}
