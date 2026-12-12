import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Writing Tools over the rendered document, through the canvas's `NSWritingToolsCoordinator`: the block views' own
/// Writing Tools stay off (`TextBlockView`), since each holds one block, and a rewrite runs across several.
///
/// Writing Tools reads one context, the text of whole blocks around what it works on, joined by line breaks as
/// `DocumentText` joins them, so a context offset is an offset from where its first block's text starts. Code, tables,
/// and other blocks without inline text, a paragraph's images, footnote markers and code spans, and the breaks between
/// blocks are in it, excluded (`BlockListView.writingToolsKeptRuns`). Each change goes into the model exactly as sent,
/// or not at all (`MarkdownDocument.replaceText(in:with:keeping:)`): Writing Tools' later offsets assume its own text,
/// whatever the view returns from the change.
///
/// Everything a session changes undoes as one step, recorded as it ends: when Writing Tools goes inactive, or before an
/// edit of the person's own (typing, undo, a command), which also stops it, since its offsets would no longer fit.
final class WritingToolsSession: NSObject {
    weak var list: BlockListView?
    /// The contexts handed out: where each one's first block is, and how long its text is now.
    private var contexts: [UUID: (first: Int, length: Int)] = [:]
    /// The document before the session's first change, with the caret and selection then.
    private var before: EditSnapshot?
    /// The blocks the session changed, in the document as it is now: what undoing it shows afresh.
    private(set) var changed: Range<Int>?
    /// Set while a change from Writing Tools commits, which isn't the person's own edit.
    private(set) var isApplying = false
    /// What Writing Tools is doing, as it last said (`willChangeTo`): the coordinator's own `state` changes only after.
    private(set) var state = NSWritingToolsCoordinator.State.inactive
    /// The text an animation hid or dimmed, by animation and range, to show again when it finishes.
    var hidden: [HiddenText.Key: [HiddenText]] = [:]

    // MARK: - Contexts

    /// The context for a new operation, which replaces the last one's.
    func makeContexts(for scope: NSWritingToolsCoordinator.ContextScope) -> [NSWritingToolsCoordinator.Context] {
        contexts = [:]
        guard let list, let made = list.writingToolsContext(for: scope) else {
            return []
        }
        contexts[made.context.identifier] = (made.first, made.context.attributedString.length)
        return [made.context]
    }

    /// Where `range` of `context`'s text is in the document's text (`DocumentText`).
    func documentRange(of range: NSRange, in context: NSWritingToolsCoordinator.Context) -> NSRange? {
        guard let list, let document = list.engine.document, let found = contexts[context.identifier],
              found.first < document.leaves.count, NSMaxRange(range) <= found.length else {
            return nil
        }
        return NSRange(location: DocumentText(document).start(ofLeaf: found.first) + range.location, length: range.length)
    }

    // MARK: - Changes

    /// Puts `replacement` in place of `range` of `context`'s text, around what Writing Tools was told to leave alone,
    /// returning what went in; or `nil` when it can't go in exactly as given (Writing Tools' later offsets assume it did).
    func replace(_ range: NSRange, in context: NSWritingToolsCoordinator.Context, with replacement: NSAttributedString) -> NSAttributedString? {
        guard let list, list.isEditable else {
            return nil
        }
        // A composition lands first, as an edit of the person's own, which ends the session; its offsets are then the
        // text's before the composition, which no longer fit.
        list.commitMarkedText()
        guard let document = list.engine.document, let found = contexts[context.identifier], let target = documentRange(of: range, in: context),
              let bounds = Range(target), let first = DocumentText(document).leaf(containing: target.location)?.index else {
            return nil
        }
        let string = replacement.string
        // Text for the same text (an empty one for none) changes nothing: no commit, whose span, finding no change,
        // would be the document's first block, widening the session's from there. The same units: text composed
        // otherwise (`é` for `e` and its accent) is another length, which Writing Tools' later offsets count.
        if DocumentText(document).string(in: bounds).utf16.elementsEqual(string.utf16) {
            return NSAttributedString(string: string)
        }
        let base = DocumentText(document).start(ofLeaf: found.first)
        let kept = list.writingToolsKeptRuns(in: base..<(base + found.length))
        var trial = document
        guard trial.replaceText(in: bounds, with: string, keeping: kept), Self.reads(trial, as: document, with: string, at: target) else {
            return nil
        }
        if before == nil {
            before = EditSnapshot(document: document, start: first, caret: list.engine.caretPosition(), selection: list.engine.selection)
        }
        isApplying = true
        defer { isApplying = false }
        var applied = false
        let last = max(DocumentText(document).leaf(containing: base + max(found.length - 1, 0))?.index ?? found.first, found.first)
        guard let committed = list.engine.commitEdit(diffing: { document in
            // In the document the change lands in, which can hold less than the view's: its context's blocks with the text
            // they were read with (`takeModelText(ofLeaves:into:)`), counted from where the first starts there, past
            // blocks before it that lack blanks the view's hold.
            list.engine.takeModelText(ofLeaves: found.first...last, into: &document)
            let shift = DocumentText(document).start(ofLeaf: found.first) - base
            let shifted = { (range: Range<Int>) in (range.lowerBound + shift)..<(range.upperBound + shift) }
            applied = document.replaceText(in: shifted(bounds), with: string, keeping: kept.map(shifted))
        }), applied else {
            return nil
        }
        // A reload landed as the change went in (an input method turning the run loop as the keyboard moved), whose
        // blocks the session's step, made against the ones before, would put back over: the session ends without one.
        guard list.engine.document?.leaves.isIdentical(to: committed.document.leaves) == true else {
            (before, changed, isApplying) = (nil, nil, false)
            personWillEdit()
            return nil
        }
        changed = Self.union(changed, committed.span, delta: committed.document.leaves.count - document.leaves.count)
        contexts[context.identifier] = (found.first, found.length + (string as NSString).length - range.length)
        // A change from the panel can come once Writing Tools is already inactive: a step of its own, then.
        if state == .inactive {
            end()
        }
        return NSAttributedString(string: string)
    }

    /// Whether `edited` reads as `original` with `target` replaced by `string`, as Writing Tools' later offsets assume.
    private static func reads(_ edited: MarkdownDocument, as original: MarkdownDocument, with string: String, at target: NSRange) -> Bool {
        let length = (string as NSString).length
        let text = DocumentText(edited)
        return text.length == DocumentText(original).length + length - target.length
            && text.string(in: target.location..<(target.location + length)).utf16.elementsEqual(string.utf16)
    }

    /// `known`, blocks changed in a document, with `span` (the blocks an edit changed in it) added, as they stand in the
    /// document the edit made, `delta` blocks longer.
    static func union(_ known: Range<Int>?, _ span: Range<Int>, delta: Int) -> Range<Int> {
        let added = span.lowerBound..<max(span.upperBound + delta, span.lowerBound)
        guard let known else {
            return added
        }
        let lower = known.lowerBound >= span.upperBound ? known.lowerBound + delta : min(known.lowerBound, span.lowerBound)
        let upper = known.upperBound > span.upperBound ? known.upperBound + delta : max(known.upperBound, added.upperBound)
        return min(lower, added.lowerBound)..<max(upper, added.upperBound)
    }

    /// Records what the session changed as one undo step.
    func end() {
        defer {
            before = nil
            changed = nil
        }
        guard let list, var snapshot = before, let changed, let document = list.engine.document else {
            return
        }
        snapshot.diffs = true
        snapshot.span = changed.clamped(to: 0..<document.leaves.count)
        list.engine.history.recordStructural(snapshot, named: "Writing Tools")
    }

    /// Before an edit of the person's own: the session's changes become their own step, and Writing Tools stops, since
    /// the offsets it holds would no longer fit the text.
    func personWillEdit() {
        guard !isApplying else {
            return
        }
        // Even once inactive, a change can still come from the panel (Replace), against the text the contexts were read
        // from: after this edit, that's no longer the text.
        contexts = [:]
        guard let coordinator = list?.canvas.writingToolsCoordinator, state != .inactive || before != nil else {
            return
        }
        end()
        state = .inactive
        coordinator.stopWritingTools()
        list?.showAllHiddenForWritingTools()
    }
}

/// Text an animation hid or dimmed: a run of a block's text and the temporary color another animation had given it there,
/// to put back.
struct HiddenText {
    struct Key: Hashable {
        let animation: Int
        let location: Int
        let length: Int
    }

    let block: BlockID
    let range: NSRange
    let colors: [(NSRange, Any)]
}

extension WritingToolsSession: NSWritingToolsCoordinator.Delegate {
    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsContextsFor scope: NSWritingToolsCoordinator.ContextScope,
        completion: @escaping ([NSWritingToolsCoordinator.Context]) -> Void
    ) {
        completion(makeContexts(for: scope))
    }

    // swiftlint:disable:next function_parameter_count
    func writingToolsCoordinator( // AppKit's delegate requirement, whose parameters aren't this type's to choose.
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        replace range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        proposedText replacementText: NSAttributedString,
        reason: NSWritingToolsCoordinator.TextReplacementReason,
        animationParameters: NSWritingToolsCoordinator.AnimationParameters?,
        completion: @escaping (NSAttributedString?) -> Void
    ) {
        completion(replace(range, in: context, with: replacementText))
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        select ranges: [NSValue],
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        if let range = ranges.first.flatMap({ documentRange(of: $0.rangeValue, in: context) }) {
            list?.selectAccessibilityRange(range)
        }
        completion()
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsBoundingBezierPathsFor range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping ([NSBezierPath]) -> Void
    ) {
        let rects = documentRange(of: range, in: context).map { list?.writingToolsLineRects(for: $0) ?? [] } ?? []
        completion(rects.map { NSBezierPath(rect: $0) })
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsUnderlinePathsFor range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping ([NSBezierPath]) -> Void
    ) {
        let rects = documentRange(of: range, in: context).map { list?.writingToolsLineRects(for: $0) ?? [] } ?? []
        completion(rects.map { NSBezierPath(rect: NSRect(x: $0.minX, y: $0.maxY - 1, width: $0.width, height: 2)) })
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        prepareFor textAnimation: NSWritingToolsCoordinator.TextAnimation,
        for range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        if var target = documentRange(of: range, in: context), let found = contexts[context.identifier] {
            if textAnimation == .translate {
                // The text after the insertion moves aside: all of it, to the end of the context.
                target.length = found.length - range.location
            }
            list?.hideForWritingTools(target, dimming: textAnimation == .anticipateInactive, key: key(textAnimation, range))
        }
        completion()
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsPreviewFor textAnimation: NSWritingToolsCoordinator.TextAnimation,
        of range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping ([NSTextPreview]?) -> Void
    ) {
        completion(documentRange(of: range, in: context).flatMap { list?.writingToolsPreviews(of: $0) })
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsPreviewFor rect: NSRect,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping (NSTextPreview?) -> Void
    ) {
        completion(list?.writingToolsPreview(of: rect))
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        finish textAnimation: NSWritingToolsCoordinator.TextAnimation,
        for range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        // Writing Tools can finish an animation over another range than it prepared it for (the text after an insertion,
        // once inserted): then every one of its kind shows again.
        let finished = key(textAnimation, range)
        for key in hidden[finished] == nil ? hidden.keys.filter({ $0.animation == finished.animation }) : [finished] {
            list?.showHiddenForWritingTools(key: key)
        }
        completion()
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsSingleContainerSubrangesOf range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping ([NSValue]) -> Void
    ) {
        guard let target = documentRange(of: range, in: context), let pieces = list?.blockRanges(in: target) else {
            completion([NSValue(range: range)])
            return
        }
        let shift = target.location - range.location
        completion(pieces.map { NSValue(range: NSRange(location: $0.location - shift, length: $0.length)) })
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsDecorationContainerViewFor range: NSRange,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping (NSView) -> Void
    ) {
        completion(writingToolsCoordinator.view ?? NSView())
    }

    func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        willChangeTo newState: NSWritingToolsCoordinator.State,
        completion: @escaping () -> Void
    ) {
        state = newState
        if newState == .inactive {
            end()
            list?.showAllHiddenForWritingTools()
        }
        completion()
    }

    private func key(_ animation: NSWritingToolsCoordinator.TextAnimation, _ range: NSRange) -> HiddenText.Key {
        HiddenText.Key(animation: animation.rawValue, location: range.location, length: range.length)
    }
}
