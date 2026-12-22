import MarkneatEditorCore
import MarkneatKit
import UIKit

/// The rendered document as VoiceOver reads it: the canvas is one element over the whole model's display text
/// (`DocumentText`), read by lines and pages as content, with its caret, selection and typing through its own
/// `UITextInput`. One element rather than one per block view, which are hidden: only the blocks near the screen have
/// views, so reading view by view would stop where they end. Lines are `DocumentText`'s: a wrapped paragraph is one,
/// without the wrapped lines the Mac adds.
extension BlockListCanvasUIView: UIAccessibilityReadingContent {
    override var isAccessibilityElement: Bool {
        get { list != nil }
        set {}
    }

    override var accessibilityLabel: String? {
        get { "Note" }
        set {}
    }

    override var accessibilityValue: String? {
        get { accessibilityPageContent() }
        set {}
    }

    override var accessibilityTraits: UIAccessibilityTraits {
        get { .causesPageTurn }
        set {}
    }

    override var accessibilityTextInputResponder: (any UITextInput)? {
        get { self }
        set {}
    }

    /// What shows of it, not the whole document's height.
    override var accessibilityFrame: CGRect {
        get {
            guard let list else {
                return super.accessibilityFrame
            }
            return UIAccessibility.convertToScreenCoordinates(list.bounds.inset(by: list.adjustedContentInset), in: list)
        }
        set {}
    }

    override var accessibilityCustomRotors: [UIAccessibilityCustomRotor]? {
        get {
            [UIAccessibilityCustomRotor(systemType: .heading) { [weak self] predicate in
                self?.heading(after: predicate.currentItem, forward: predicate.searchDirection == .next)
            }]
        }
        set {}
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            list?.engine.caretActions().map { action in
                UIAccessibilityCustomAction(name: action.name) { _ in action.perform() }
            }
        }
        set {}
    }

    /// Takes the keyboard where the person is reading, not where VoiceOver's tap at the middle would land (a task's
    /// box, a link): the block that last had it, while it shows, or the first block whose top shows.
    override func accessibilityActivate() -> Bool {
        guard let list, list.engine.isEditable else {
            return false
        }
        guard !isFirstResponder else {
            return true
        }
        let engine = list.engine
        if let block = engine.keyboardBlock?.textBlock, engine.item(of: block) != nil, block.frameInList.intersects(shownRect) {
            take(block)
            return true
        }
        engine.placeCaretInView()
        // No block's top on screen (a paragraph taller than it): the caret goes where the screen starts, or the canvas
        // would hold the keyboard with nothing to type into.
        if editedBlock == nil, let place = shownTop, engine.takesCaret(place.index) {
            engine.restoreCaret(at: place)
        }
        return true
    }

    /// What shows of the canvas, inside the bars and the keyboard.
    private var shownRect: CGRect {
        list.map { convert($0.bounds.inset(by: $0.adjustedContentInset), from: $0) } ?? .zero
    }

    /// The place where the screen starts, in the first block showing there: not the block before, as a point in the gap
    /// above a block finds, nor one showing less than half a point, a scroll's rounding (as `captureAnchor` skips).
    private var shownTop: DocumentPosition? {
        guard let engine = list?.engine, engine.index.count > 0 else {
            return nil
        }
        let geometry = engine.columnGeometry()
        let top = shownRect.minY
        var leaf = engine.index.leaf(ofItem: engine.index.item(at: Double(top - geometry.top)))
        if leaf + 1 < engine.index.leafCount, engine.blockBottom(ofLeaf: leaf, geometry) - top < 0.5 {
            leaf += 1
        }
        return engine.position(at: CGPoint(x: geometry.leading, y: max(top, engine.blockTop(ofLeaf: leaf, geometry))))
    }

    // MARK: Reading content

    func accessibilityLineNumber(for point: CGPoint) -> Int {
        guard let text = documentText, let place = list?.engine.position(at: point) else {
            return NSNotFound
        }
        return text.line(containing: offset(of: place, in: text)) ?? NSNotFound
    }

    func accessibilityContent(forLineNumber lineNumber: Int) -> String? {
        NotesActivity.count(in: window)
        guard let text = documentText, let range = text.range(ofLine: lineNumber) else {
            return nil
        }
        let line = text.string(in: range)
        return line.hasSuffix("\n") ? String(line.dropLast()) : line
    }

    /// A heading's line says its level.
    func accessibilityAttributedContent(forLineNumber lineNumber: Int) -> NSAttributedString? {
        guard let content = accessibilityContent(forLineNumber: lineNumber) else {
            return nil
        }
        guard let text = documentText, let range = text.range(ofLine: lineNumber), let (leaf, _) = text.leaf(containing: range.lowerBound),
              case .heading(let level, _) = text.document.leaves[leaf].kind else {
            return NSAttributedString(string: content)
        }
        return NSAttributedString(string: content, attributes: [.accessibilityTextHeadingLevel: level])
    }

    func accessibilityFrame(forLineNumber lineNumber: Int) -> CGRect {
        guard let list, let text = documentText, let range = text.range(ofLine: lineNumber),
              let start = text.position(at: range.lowerBound) else {
            return .zero
        }
        let engine = list.engine
        let lower = engine.shownPosition(ofModel: start)
        // Up to its break, which the next line starts after.
        let end = text.position(at: max(range.upperBound - 1, range.lowerBound)).map { engine.shownPosition(ofModel: $0, endingRange: true) }
        let rects = end.map { engine.highlightRects(from: lower, to: $0) } ?? []
        let rect = rects.isEmpty ? caretRect(for: Place(lower)) : rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        return UIAccessibility.convertToScreenCoordinates(rect, in: self)
    }

    func accessibilityPageContent() -> String? {
        NotesActivity.count(in: window)
        guard let list, let text = documentText,
              let range = list.engine.findRange(showingIn: shownRect).flatMap({ Range($0) }) else {
            return nil
        }
        return text.string(in: range)
    }

    // MARK: Headings

    /// The heading past `item`, VoiceOver's last result, else the selection or where the screen starts, scrolled into
    /// view; an item naming no element goes from the document's end. A range starting a heading is that heading, as
    /// found; a caret inside one goes on from it, and one at a block's start counts the block as next.
    private func heading(after item: UIAccessibilityCustomRotorItemResult, forward: Bool) -> UIAccessibilityCustomRotorItemResult? {
        guard let list, let document = list.engine.document, !document.leaves.isEmpty else {
            return nil
        }
        let count = document.leaves.count
        var from = forward ? -1 : count
        if item.targetElement != nil, let range = item.targetRange ?? selectedTextRange ?? shownTop.map({ PlaceRange($0, $0) }) {
            let start = Place.of(range.start)
            let leaf = min(start.index, count - 1)
            if case .heading = document.leaves[leaf].kind, start.offset == 0, !range.isEmpty || length(ofLeaf: leaf) == 0 {
                from = leaf
            } else if forward {
                from = start.offset == 0 ? leaf - 1 : leaf
            } else {
                from = start.offset > 0 ? leaf + 1 : leaf
            }
        }
        guard let found = BlockListEngine.heading(after: from, forward: forward, in: document, matching: "") else {
            return nil
        }
        let geometry = list.engine.columnGeometry()
        let shown = shownRect
        if list.engine.blockTop(ofLeaf: found, geometry) < shown.minY || list.engine.blockBottom(ofLeaf: found, geometry) > shown.maxY {
            list.engine.scroll(toLeaf: found)
            list.layoutIfNeeded()
        }
        let range = PlaceRange(DocumentPosition(index: found, offset: 0), DocumentPosition(index: found, offset: length(ofLeaf: found)))
        return UIAccessibilityCustomRotorItemResult(targetElement: self, targetRange: range)
    }
}
