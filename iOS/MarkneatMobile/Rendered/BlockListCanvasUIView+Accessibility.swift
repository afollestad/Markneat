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
        get {
            NotesActivity.count(in: window)
            return shownText.flatMap { documentText?.string(in: $0) }
        }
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

    /// The text of what shows, in `documentText`.
    private var shownText: Range<Int>? {
        list.flatMap { $0.engine.findRange(showingIn: shownRect) }.flatMap { Range($0) }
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

    // MARK: Caret

    /// VoiceOver sets `selectedTextRange` behind the input system, which would keep the old caret drawn, and its capitals.
    /// Told only after UIKit's own forward Delete, which selects, then deletes, or what it selected would stay drawn.
    func followVoiceOversCaret() {
        guard voiceOver.isRunning() else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.selectionDidChange()
        }
    }

    // MARK: Pages

    /// Read All's page turn. The other directions are the scroll view's.
    override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard direction == .next, let list, let start = nextPageStart else {
            return false
        }
        let isRest = turnsToRest
        spokenPage = nil
        guard list.engine.scroll(toText: start) else {
            return false
        }
        list.layoutIfNeeded()
        let end = isRest ? endOfRest(from: start) : shownText?.upperBound ?? start
        spokenPage = list.engine.topPlace().map { SpokenPage(text: start..<max(start, end), top: $0, isRest: isRest) }
        voiceOver.post(.pageScrolled)
        return true
    }

    /// VoiceOver takes the page before it focuses the note. Starting there, Read All takes it again before turning it,
    /// which `accessibilityPageContent()` notes; coming from another element (the toolbar), it turns once, then stops.
    override func accessibilityElementDidBecomeFocused() {
        turnsToRest = true
    }

    override func accessibilityElementDidLoseFocus() {
        spokenPage = nil
        turnsToRest = false
        reading?.cancel()
    }

    /// The note's end, or in a huge one the end of the line 100,000 characters on, about two hours of speech.
    private func endOfRest(from start: Int) -> Int {
        guard let text = documentText, let line = text.line(containing: min(start + 100_000, text.length)),
              let range = text.range(ofLine: line) else {
            return start
        }
        return range.upperBound
    }

    /// Counts a page as being read while VoiceOver speaks it, asking for nothing, or a locked note would lock partway.
    /// VoiceOver doesn't say when it stops: until it leaves the note, or for as long as the slowest text takes at its
    /// usual speed (Chinese, or card numbers: 4 characters a second).
    private func countReading(of length: Int) {
        reading?.cancel()
        reading = Task { [weak self, pause = voiceOver.pause] in
            for _ in 0..<(length / 40) {
                guard (try? await pause()) != nil, let self, voiceOver.isRunning() else {
                    return
                }
                NotesActivity.count(in: window)
            }
        }
    }

    /// After the page VoiceOver last took, while its end shows or the view is still in place; else after what shows.
    private var nextPageStart: Int? {
        guard let shown = shownText, let spokenPage else {
            return shownText?.upperBound
        }
        let end = spokenPage.text.upperBound
        let isEndShown = shown.lowerBound <= end && end <= shown.upperBound
        return isEndShown || isInPlace(spokenPage) ? end : shown.upperBound
    }

    /// Whether the view is where it was for `page`, but for a scroll's rounding.
    private func isInPlace(_ page: SpokenPage) -> Bool {
        guard let top = list?.engine.topPlace() else {
            return false
        }
        return top.leaf == page.top.leaf && top.segment == page.top.segment && abs(top.offset - page.top.offset) < 0.5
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
        turnsToRest = false
        guard let text = documentText, var taken = shownText, let top = list?.engine.topPlace() else {
            return nil
        }
        var isRest = false
        if let spokenPage, isInPlace(spokenPage), taken.contains(spokenPage.text.lowerBound) {
            let start = spokenPage.text.lowerBound
            isRest = spokenPage.isRest
            taken = start..<(isRest ? endOfRest(from: start) : taken.upperBound)
        }
        spokenPage = SpokenPage(text: taken, top: top, isRest: isRest)
        countReading(of: taken.count)
        return text.string(in: taken)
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

/// The page VoiceOver last took or turned to: what shows can change while it speaks (an image loading).
struct SpokenPage {
    /// In `documentText`. The last page can start below `top`, where some of the one before still shows.
    let text: Range<Int>
    let top: BlockListPlace
    /// Whether it runs on past what shows, for a Read All that turns no more pages.
    var isRest = false
}

/// VoiceOver as the canvas asks and tells it, for a test to stand in for.
struct VoiceOverLink {
    var isRunning = { UIAccessibility.isVoiceOverRunning }
    var post = { UIAccessibility.post(notification: $0, argument: nil) }
    /// The 10 seconds `countReading(of:)` counts on, under the notes' shortest timeout (`NotesTimeout`).
    var pause: () async throws -> Void = { try await Task.sleep(for: .seconds(10)) }
}

extension UIAccessibility.Notification {
    /// UIKit's own, without a public name, for a key moving a text view's caret: VoiceOver speaks what it passed. Posted
    /// as a view takes the keyboard, it has VoiceOver miss that, and keep the arrow keys for itself (Quick Nav).
    static let caretMoved = Self(rawValue: 1017)
}
