import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import UIKit

/// Find and Replace over the rendered text for the list's `UIFindInteraction`, in find's offsets
/// (`BlockListEngine+Find.swift`).
final class RenderedFind: NSObject, UIFindInteractionDelegate, UITextSearching {
    weak var list: BlockListUIView?
    private var decorations: [NSRange: UITextSearchFoundTextStyle] = [:]
    private var highlighted: NSRange?
    /// The decorated ranges, sorted, made again once they change.
    private var sorted: [NSRange]?
    private(set) var search: Task<Void, Never>?
    /// Set while the session replaces, which searches again itself after: invalidated then, it's left with no results.
    private var isReplacing = false
    /// The document as last shown, which `documentDidChange()` tells another from.
    private var shown: MarkdownDocument?
    private var aggregator: UITextSearchAggregator<AnyHashable?>?
    private var query: (text: String, options: UITextSearchOptions)?
    private var updatesHighlights = false
    /// Whether the document had the keyboard as find began, which takes it back as find ends.
    private var hadKeyboard = false
    /// Whether a field or text view in the list's window began editing since find began, which find's end leaves the
    /// keyboard to: the window can look free by then (`findInteraction(_:didEnd:)`).
    private var keyboardTaken = false

    override init() {
        super.init()
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidBeginEditing(_:)), name: name, object: nil)
        }
    }

    // MARK: Session

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        hadKeyboard = list?.listHasKeyboard == true
        keyboardTaken = false
        list?.commitMarkedText()
        return UITextSearchingFindSession(searchableObject: self)
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        search?.cancel()
        aggregator = nil
        guard let list else {
            return
        }
        let engine = list.engine
        // Unless the person tapped into the text, which closes find: the block they're in stays as it is. A field that
        // closed find by taking the keyboard, such as the sidebar's Rename, keeps it, and an editable note stays as it was;
        // the find bar's own field isn't in the window.
        if !list.canvas.isFirstResponder {
            let editing = hadKeyboard && engine.isEditable
            if !editing {
                engine.concealSourceAsFindBarCloses()
            }
            // Once find has closed: until then the find bar's field can refuse the keyboard, and UIKit can hand the field it
            // back as it takes the bar away. A read-only note's selection shows, and copies, only while the canvas has it.
            if hadKeyboard {
                Task { [weak self, weak list] in
                    guard let self, let list, !keyboardTaken, list.keyboardIsFree else {
                        return
                    }
                    if editing, let selection = list.engine.selection {
                        list.engine.select(anchor: selection.anchor, focus: selection.focus)
                    } else {
                        _ = list.canvas.becomeFirstResponder()
                    }
                }
            }
        }
        NotificationCenter.default.post(name: PlatformWindow.keyboardDidMoveNotification, object: list.canvas)
    }

    @objc private func textDidBeginEditing(_ notification: Notification) {
        if let window = list?.window, (notification.object as? UIView)?.window === window {
            keyboardTaken = true
        }
    }

    /// The text changed under the matches found (a reload, an edit mid-search): searched afresh, as invalidating only empties
    /// the session's results. Not for the same leaves again, as the app's binding hands the view its own Replace back once
    /// SwiftUI updates.
    func documentDidChange() {
        let document = list?.engine.document
        defer { shown = document }
        if let document, let shown, document.leaves.isIdentical(to: shown.leaves) {
            return
        }
        guard let aggregator, !isReplacing else {
            return
        }
        search?.cancel()
        clearAllDecoratedFoundText()
        aggregator.invalidate()
        if let query, let session = list?.findInteraction.activeFindSession {
            session.performSearch(query: query.text, options: query.options)
        }
    }

    // MARK: Searching

    var selectedTextRange: UITextRange? {
        list.map { FoundRange($0.engine.findSelectedRange(orLastCaret: true)) }
    }

    func compare(_ foundRange: UITextRange, toRange: UITextRange, document: AnyHashable??) -> ComparisonResult {
        let lhs = FoundRange.of(foundRange), rhs = FoundRange.of(toRange)
        let order = (lhs.location, lhs.length) < (rhs.location, rhs.length) ? -1 : lhs == rhs ? 0 : 1
        return ComparisonResult(rawValue: order) ?? .orderedSame
    }

    /// Searched off the main actor, over a snapshot of the document: a 100 MB file takes a while.
    func performTextSearch(queryString: String, options: UITextSearchOptions, resultAggregator: UITextSearchAggregator<AnyHashable?>) {
        search?.cancel()
        aggregator = resultAggregator
        query = (queryString, options)
        guard let document = list?.engine.document else {
            resultAggregator.finishedSearching()
            return
        }
        let text = DocumentText(document)
        let compare = options.stringCompareOptions
        let word = Self.word(options.wordMatchMethod)
        search = Task {
            let found = await Self.matches(of: queryString, in: text, options: compare, word: word)
            guard !Task.isCancelled else {
                return
            }
            for range in found {
                resultAggregator.foundRange(FoundRange(range), searchString: queryString, document: nil)
            }
            resultAggregator.finishedSearching()
        }
    }

    @concurrent
    private nonisolated static func matches(
        of query: String, in text: DocumentText, options: NSString.CompareOptions, word: DocumentText.WordMatch
    ) async -> [NSRange] {
        text.matches(of: query, options: options, word: word)
    }

    private static func word(_ method: UITextSearchOptions.WordMatchMethod) -> DocumentText.WordMatch {
        switch method {
        case .startsWith: .wordStart
        case .fullWord: .wholeWord
        default: .anywhere
        }
    }

    // MARK: Showing

    func willHighlight(foundTextRange: UITextRange, document: AnyHashable??) {
        list?.engine.selectFound(FoundRange.of(foundTextRange))
    }

    func scrollRangeToVisible(_ range: UITextRange, inDocument: AnyHashable??) {
        list?.engine.revealFound(FoundRange.of(range))
    }

    func decorate(foundTextRange: UITextRange, document: AnyHashable??, usingStyle: UITextSearchFoundTextStyle) {
        let range = FoundRange.of(foundTextRange)
        let old = decorations[range]
        if old != usingStyle {
            decorations[range] = usingStyle == .normal ? nil : usingStyle
            if usingStyle == .highlighted {
                highlighted = range
            } else if highlighted == range {
                highlighted = nil
            }
            // Not for Find Next's restyling, which keeps the same ranges.
            if old == nil || usingStyle == .normal {
                sorted = nil
            }
            highlightsDidChange()
        }
    }

    func clearAllDecoratedFoundText() {
        if !decorations.isEmpty {
            decorations = [:]
            highlighted = nil
            sorted = nil
            highlightsDidChange()
        }
    }

    /// Updates the highlights once for all of a search's decorations, which come one match at a time.
    private func highlightsDidChange() {
        guard !updatesHighlights else {
            return
        }
        updatesHighlights = true
        Task { [weak self] in
            self?.updatesHighlights = false
            self?.updateHighlights()
        }
    }

    /// Hands the canvas the rects of the decorated matches on the lines that show, from where the blocks are now, as a
    /// one-letter search in a long code block matches thousands of times; a rendered block is outlined once.
    func updateHighlights() {
        guard let list else {
            return
        }
        let engine = list.engine
        let visible = list.bounds
        guard !decorations.isEmpty, let document = engine.document, let blocks = engine.findRange(showingIn: visible) else {
            list.canvas.findHighlights = FindHighlights()
            return
        }
        let text = DocumentText(document)
        if sorted == nil {
            sorted = decorations.keys.sorted { ($0.location, $0.length) < ($1.location, $1.length) }
        }
        let currentLeaf = highlighted.flatMap { text.position(at: $0.location)?.index }
        var highlights = FindHighlights()
        var matches = BlockListEngine.matches(sorted ?? [], within: Self.lines(showingIn: visible, of: blocks, text, engine))
        while let range = matches.popFirst() {
            guard let first = text.position(at: range.location), let last = text.position(at: NSMaxRange(range)) else {
                continue
            }
            if let rects = engine.segmentFoundRects(range, from: text.start(ofLeaf: first.index), ofLeaf: first.index) {
                if range == highlighted {
                    highlights.current += rects
                } else {
                    highlights.found += rects
                }
                continue
            }
            guard engine.holdsCaret(first.index) else {
                let rect = Self.rect(ofBlock: first.index, engine)
                if first.index == currentLeaf {
                    highlights.current.append(rect)
                } else {
                    highlights.found.append(rect)
                }
                let next = first.index + 1 < document.leaves.count ? text.start(ofLeaf: first.index + 1) : text.length
                matches = matches.drop { $0.location < next }
                continue
            }
            let end = last.index == first.index ? last : DocumentPosition(index: first.index, offset: engine.length(ofLeaf: first.index))
            let rects = engine.highlightRects(from: engine.shownPosition(ofModel: first), to: engine.shownPosition(ofModel: end, endingRange: true))
            if range == highlighted {
                highlights.current += rects
            } else {
                highlights.found += rects
            }
        }
        list.canvas.findHighlights = highlights
    }

    private static func rect(ofBlock leaf: Int, _ engine: BlockListEngine) -> CGRect {
        let geometry = engine.columnGeometry()
        let top = engine.blockTop(ofLeaf: leaf, geometry)
        return CGRect(x: geometry.leading, y: top, width: geometry.width, height: engine.blockBottom(ofLeaf: leaf, geometry) - top)
    }

    /// `blocks` narrowed to the lines in `visible` where they hold a caret or show in segments; another block counts whole.
    private static func lines(showingIn visible: CGRect, of blocks: NSRange, _ text: DocumentText, _ engine: BlockListEngine) -> NSRange {
        let geometry = engine.columnGeometry()
        func offset(at point: CGPoint) -> Int? {
            if let offset = engine.segmentFindOffset(at: point, text) {
                return offset
            }
            guard let place = engine.position(at: point), engine.holdsCaret(place.index) else {
                return nil
            }
            return text.offset(of: engine.modelPosition(ofShown: place))
        }
        let start = offset(at: CGPoint(x: geometry.leading, y: visible.minY)).map { max($0, blocks.location) } ?? blocks.location
        let end = offset(at: CGPoint(x: geometry.leading + geometry.width, y: visible.maxY)).map { min($0 + 1, NSMaxRange(blocks)) }
            ?? NSMaxRange(blocks)
        return NSRange(location: start, length: max(end - start, 0))
    }

    // MARK: Replacing

    var supportsTextReplacement: Bool {
        list?.engine.isEditable == true
    }

    func shouldReplace(foundTextRange: UITextRange, document: AnyHashable??, withText: String) -> Bool {
        list?.engine.canReplace(FoundRange.of(foundTextRange)) == true
    }

    func replace(foundTextRange: UITextRange, document: AnyHashable??, withText: String) {
        isReplacing = true
        defer { isReplacing = false }
        list?.engine.replaceFound([(FoundRange.of(foundTextRange), withText)], named: "Replace")
    }

    func replaceAll(queryString: String, options: UITextSearchOptions, withText: String) {
        guard let engine = list?.engine, let document = engine.document else {
            return
        }
        let found = DocumentText(document).matches(of: queryString, options: options.stringCompareOptions, word: Self.word(options.wordMatchMethod))
        isReplacing = true
        defer { isReplacing = false }
        engine.replaceFound(found.map { ($0, withText) }, named: "Replace All")
    }
}

/// The matches find shows, in the canvas's coordinates: the highlighted one filled, the rest outlined.
struct FindHighlights: Equatable {
    var found: [CGRect] = []
    var current: [CGRect] = []

    func draw(in dirtyRect: CGRect) {
        UIColor.systemYellow.withAlphaComponent(0.5).setFill()
        for rect in current where rect.intersects(dirtyRect) {
            UIBezierPath(roundedRect: rect.insetBy(dx: -1.5, dy: 0.5), cornerRadius: 3).fill()
        }
        CanvasPainter.drawFindOutlines(found, in: dirtyRect)
    }
}

/// Edit ▸ Find's items, and ⌘F and ⌘G, while the document has the keyboard.
extension BlockListCanvasUIView {
    override func find(_ sender: Any?) {
        list?.findInteraction.presentFindNavigator(showingReplace: false)
    }

    override func findAndReplace(_ sender: Any?) {
        list?.findInteraction.presentFindNavigator(showingReplace: true)
    }

    override func findNext(_ sender: Any?) {
        list?.findInteraction.findNext()
    }

    override func findPrevious(_ sender: Any?) {
        list?.findInteraction.findPrevious()
    }

    func canPerformFindAction(_ action: Selector) -> Bool? {
        switch action {
        case #selector(find(_:)), #selector(findNext(_:)), #selector(findPrevious(_:)): true
        case #selector(findAndReplace(_:)): isEditable
        default: nil
        }
    }
}

/// A range of find's string.
private final class FoundRange: UITextRange {
    let range: NSRange

    init(_ range: NSRange) {
        self.range = range
    }

    static func of(_ range: UITextRange) -> NSRange {
        (range as? FoundRange)?.range ?? NSRange(location: 0, length: 0)
    }

    override var start: UITextPosition {
        FoundPosition(range.location)
    }

    override var end: UITextPosition {
        FoundPosition(NSMaxRange(range))
    }

    override var isEmpty: Bool {
        range.length == 0
    }

    /// Alike for the same range, which the session's ordered set of matches keeps once.
    nonisolated override func isEqual(_ object: Any?) -> Bool {
        (object as? FoundRange)?.range == range
    }

    nonisolated override var hash: Int {
        range.hashValue
    }
}

private final class FoundPosition: UITextPosition {
    let offset: Int

    init(_ offset: Int) {
        self.offset = offset
    }
}
