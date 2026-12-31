import Foundation
import MarkneatKit

/// Writing Tools over the rendered document, through the canvas's coordinator: the block views' own Writing Tools stay
/// off, since each holds one block, and a rewrite runs across several.
///
/// Writing Tools reads one context, the text of whole blocks around what it works on, joined by line breaks as
/// `DocumentText` joins them, so a context offset is an offset from where its first block's text starts. Code, tables,
/// and other blocks without inline text, a paragraph's images, footnote markers and code spans, and the breaks between
/// blocks are in it, excluded (`BlockListEngine.writingToolsKeptRuns`). Each change goes into the model exactly as sent,
/// or not at all (`MarkdownDocument.replaceText(in:with:keeping:)`): Writing Tools' later offsets assume its own text,
/// whatever the view returns from the change.
///
/// Everything a session changes undoes as one step, recorded as it ends: when Writing Tools goes inactive, or before an
/// edit of the person's own (typing, undo, a command), which also stops it, since its offsets would no longer fit.
package final class WritingToolsSession: NSObject {
    static let stepName = "Writing Tools"

    weak var engine: BlockListEngine?
    /// The canvas's, which the host holds (`makeCoordinator()`).
    package private(set) weak var coordinator: WritingToolsCoordinator?
    /// The contexts handed out: where each one's first block is, and how long its text is now.
    private var contexts: [UUID: (first: Int, length: Int)] = [:]
    /// The document before the session's first change, with the caret and selection then.
    private var before: EditSnapshot?
    /// The blocks the session changed, in the document as it is now: what undoing it shows afresh.
    package private(set) var changed: Range<Int>?
    /// Set while a change from Writing Tools commits, which isn't the person's own edit.
    private(set) var isApplying = false
    /// What Writing Tools is doing, as it last said (`willChangeTo`): the coordinator's own `state` changes only after.
    package private(set) var state = WritingToolsCoordinator.State.inactive
    /// The text an animation hid or dimmed, by animation and range, to show again when it finishes.
    var hidden: [HiddenText.Key: [HiddenText]] = [:]

    /// A coordinator for the canvas to hold, off until the document can be edited (`availabilityDidChange()`).
    package func makeCoordinator() -> WritingToolsCoordinator {
        let coordinator = WritingToolsCoordinator(delegate: self)
        coordinator.preferredBehavior = .none
        // Markdown keeps no fonts or attributes, only text and its own syntax.
        coordinator.preferredResultOptions = .plainText
        self.coordinator = coordinator
        return coordinator
    }

    /// Writing Tools runs while the document can be edited and may be read; when it can't, any session ends.
    func availabilityDidChange() {
        guard let coordinator, let engine else {
            return
        }
        let runs = engine.isEditable && engine.allowsWritingTools
        if !runs {
            personWillEdit()
        }
        coordinator.preferredBehavior = runs ? .complete : .none
    }

    // MARK: - Contexts

    /// The context for a new operation, which replaces the last one's.
    package func makeContexts(for scope: WritingToolsCoordinator.ContextScope) -> [WritingToolsCoordinator.Context] {
        contexts = [:]
        guard let engine, engine.allowsWritingTools, let made = engine.writingToolsContext(for: scope) else {
            return []
        }
        contexts[made.context.identifier] = (made.first, made.context.attributedString.length)
        return [made.context]
    }

    /// Where `range` of `context`'s text is in the document's text (`DocumentText`).
    func documentRange(of range: NSRange, in context: WritingToolsCoordinator.Context) -> NSRange? {
        guard let document = engine?.document, let found = contexts[context.identifier],
              found.first < document.leaves.count, NSMaxRange(range) <= found.length else {
            return nil
        }
        return NSRange(location: DocumentText(document).start(ofLeaf: found.first) + range.location, length: range.length)
    }

    // MARK: - Changes

    /// Puts `replacement` in place of `range` of `context`'s text, around what Writing Tools was told to leave alone,
    /// returning what went in; or `nil` when it can't go in exactly as given (Writing Tools' later offsets assume it did).
    package func replace(_ range: NSRange, in context: WritingToolsCoordinator.Context, with replacement: NSAttributedString) -> NSAttributedString? {
        guard let engine, engine.isEditable else {
            return nil
        }
        // A composition lands first, as an edit of the person's own, which ends the session; its offsets are then the
        // text's before the composition, which no longer fit.
        engine.host.commitMarkedText()
        guard let document = engine.document, let found = contexts[context.identifier], let target = documentRange(of: range, in: context),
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
        let kept = engine.writingToolsKeptRuns(in: base..<(base + found.length))
        var trial = document
        guard trial.replaceText(in: bounds, with: string, keeping: kept), Self.reads(trial, as: document, with: string, at: target) else {
            return nil
        }
        if before == nil {
            before = EditSnapshot(document: document, start: first, caret: engine.caretPosition(), selection: engine.selection)
        }
        isApplying = true
        defer { isApplying = false }
        var applied = false
        let last = max(DocumentText(document).leaf(containing: base + max(found.length - 1, 0))?.index ?? found.first, found.first)
        guard let committed = engine.commitEdit(diffing: { document in
            // In the document the change lands in, which can hold less than the view's: its context's blocks with the text
            // they were read with (`takeModelText(ofLeaves:into:)`), counted from where the first starts there, past
            // blocks before it that lack blanks the view's hold.
            engine.takeModelText(ofLeaves: found.first...last, into: &document)
            let shift = DocumentText(document).start(ofLeaf: found.first) - base
            let shifted = { (range: Range<Int>) in (range.lowerBound + shift)..<(range.upperBound + shift) }
            applied = document.replaceText(in: shifted(bounds), with: string, keeping: kept.map(shifted))
        }), applied else {
            return nil
        }
        // A reload landed as the change went in (an input method turning the run loop as the keyboard moved), whose
        // blocks the session's step, made against the ones before, would put back over: the session ends without one.
        guard engine.document?.leaves.isIdentical(to: committed.document.leaves) == true else {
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
        guard let engine, var snapshot = before, let changed, let document = engine.document else {
            return
        }
        snapshot.diffs = true
        snapshot.span = changed.clamped(to: 0..<document.leaves.count)
        engine.history.recordStructural(snapshot, named: Self.stepName)
    }

    /// Before an edit of the person's own: the session's changes become their own step, and Writing Tools stops, since
    /// the offsets it holds would no longer fit the text.
    package func personWillEdit() {
        guard !isApplying else {
            return
        }
        // Even once inactive, a change can still come from the panel (Replace), against the text the contexts were read
        // from: after this edit, that's no longer the text.
        contexts = [:]
        guard let coordinator, state != .inactive || before != nil else {
            return
        }
        end()
        state = .inactive
        coordinator.stopWritingTools()
        engine?.showAllHiddenForWritingTools()
    }
}

/// Text an animation hid or dimmed: a run of a block's text as `view` showed it at `version`, and how.
struct HiddenText {
    struct Key: Hashable {
        let animation: Int
        let location: Int
        let length: Int
    }

    let block: BlockID
    let range: NSRange
    weak var view: (any BlockTextHosting)?
    let version: Int
    let look: AnimationLook
}

extension WritingToolsSession: WritingToolsCoordinator.Delegate {
    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsContextsFor scope: WritingToolsCoordinator.ContextScope,
        completion: @escaping ([WritingToolsCoordinator.Context]) -> Void
    ) {
        completion(makeContexts(for: scope))
    }

    // swiftlint:disable:next function_parameter_count
    package func writingToolsCoordinator( // The coordinator's delegate requirement, whose parameters aren't this type's to choose.
        _ writingToolsCoordinator: WritingToolsCoordinator,
        replace range: NSRange,
        in context: WritingToolsCoordinator.Context,
        proposedText replacementText: NSAttributedString,
        reason: WritingToolsCoordinator.TextReplacementReason,
        animationParameters: WritingToolsCoordinator.AnimationParameters?,
        completion: @escaping (NSAttributedString?) -> Void
    ) {
        completion(replace(range, in: context, with: replacementText))
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        select ranges: [NSValue],
        in context: WritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        if let range = ranges.first.flatMap({ documentRange(of: $0.rangeValue, in: context) }) {
            engine?.selectDocumentRange(range)
        }
        completion()
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsBoundingBezierPathsFor range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping ([PlatformBezierPath]) -> Void
    ) {
        let rects = documentRange(of: range, in: context).map { engine?.writingToolsLineRects(for: $0) ?? [] } ?? []
        completion(rects.map { PlatformBezierPath(rect: $0) })
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsUnderlinePathsFor range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping ([PlatformBezierPath]) -> Void
    ) {
        let rects = documentRange(of: range, in: context).map { engine?.writingToolsLineRects(for: $0) ?? [] } ?? []
        completion(rects.map { PlatformBezierPath(rect: CGRect(x: $0.minX, y: $0.maxY - 1, width: $0.width, height: 2)) })
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        prepareFor textAnimation: WritingToolsCoordinator.TextAnimation,
        for range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        if var target = documentRange(of: range, in: context), let found = contexts[context.identifier] {
            if textAnimation.movesRest {
                // The text after the insertion moves aside: all of it, to the end of the context.
                target.length = found.length - range.location
            }
            engine?.hideForWritingTools(target, dimming: textAnimation.dims, key: key(textAnimation, range))
        }
        completion()
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsPreviewFor textAnimation: WritingToolsCoordinator.TextAnimation,
        of range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping (WritingToolsPreview?) -> Void
    ) {
        completion(documentRange(of: range, in: context).flatMap { engine?.writingToolsPreviews(of: $0) })
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        finish textAnimation: WritingToolsCoordinator.TextAnimation,
        for range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping () -> Void
    ) {
        // Writing Tools can finish an animation over another range than it prepared it for (the text after an insertion,
        // once inserted): then every one of its kind shows again.
        let finished = key(textAnimation, range)
        for key in hidden[finished] == nil ? hidden.keys.filter({ $0.animation == finished.animation }) : [finished] {
            engine?.showHiddenForWritingTools(key: key)
        }
        completion()
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsSingleContainerSubrangesOf range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping ([NSValue]) -> Void
    ) {
        guard let target = documentRange(of: range, in: context), let pieces = engine?.blockRanges(in: target) else {
            completion([NSValue(range: range)])
            return
        }
        let shift = target.location - range.location
        completion(pieces.map { NSValue(range: NSRange(location: $0.location - shift, length: $0.length)) })
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        requestsDecorationContainerViewFor range: NSRange,
        in context: WritingToolsCoordinator.Context,
        completion: @escaping (PlatformView) -> Void
    ) {
        completion(writingToolsCoordinator.view ?? PlatformView())
    }

    package func writingToolsCoordinator(
        _ writingToolsCoordinator: WritingToolsCoordinator,
        willChangeTo newState: WritingToolsCoordinator.State,
        completion: @escaping () -> Void
    ) {
        state = newState
        if newState == .inactive {
            end()
            engine?.showAllHiddenForWritingTools()
        }
        completion()
    }

    private func key(_ animation: WritingToolsCoordinator.TextAnimation, _ range: NSRange) -> HiddenText.Key {
        HiddenText.Key(animation: animation.rawValue, location: range.location, length: range.length)
    }
}
