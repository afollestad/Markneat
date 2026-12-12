import AppKit
import MarkneatEditorCore
import MarkneatKit

/// What Writing Tools (`WritingToolsSession`) reads and shows of the rendered document: its contexts, in `DocumentText`'s
/// offsets, and where their text is on screen, for its marks and animations. Only blocks laid out with the caret's text
/// have lines to mark or animate; Writing Tools still changes the text of any others in its context.
extension BlockListView {
    /// The most text one context holds, in UTF-16 units: Writing Tools reads a few pages at once, and a whole large
    /// document gathered for it would take seconds. A document longer than this gives the text on screen instead.
    static let writingToolsLimit = 200_000

    /// Attaches the coordinator, off until the document can be edited (`isEditable`).
    func setUpWritingTools() {
        writingTools.list = self
        let coordinator = NSWritingToolsCoordinator(delegate: writingTools)
        coordinator.preferredBehavior = .none
        // Markdown keeps no fonts or attributes, only text and its own syntax.
        coordinator.preferredResultOptions = .plainText
        canvas.writingToolsCoordinator = coordinator
    }

    /// Writing Tools runs while the document can be edited; when it can't, any session ends.
    package func writingToolsEditabilityDidChange() {
        guard let coordinator = canvas.writingToolsCoordinator else {
            return
        }
        if !isEditable {
            writingTools.personWillEdit()
        }
        coordinator.preferredBehavior = isEditable ? .complete : .none
    }

    /// Whether Writing Tools can change leaf `leafIndex`'s text: inline text shown whole. Others are in its contexts
    /// only as excluded text.
    func takesWritingTools(_ leafIndex: Int) -> Bool {
        guard let document = engine.document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        switch leaf.kind {
        case .paragraph, .heading, .empty:
            return engine.segmented[leaf.id] == nil
        default:
            return false
        }
    }

    // MARK: - Contexts

    /// The context for `scope`, with the index of its first block: the whole blocks the selection touches, with the
    /// selection as its range, or the blocks on screen, or the whole document (as for a caret alone, which Writing
    /// Tools works through whole).
    func writingToolsContext(for scope: NSWritingToolsCoordinator.ContextScope) -> (context: NSWritingToolsCoordinator.Context, first: Int)? {
        guard let document = engine.document, engine.index.count > 0 else {
            return nil
        }
        let text = DocumentText(document)
        let selected = accessibilitySelectedRange()
        var leaves = 0...(document.leaves.count - 1)
        var range: NSRange?
        if scope == .userSelection, selected.length > 0 {
            let first = text.leaf(containing: selected.location)?.index ?? 0
            leaves = first...(text.leaf(containing: NSMaxRange(selected) - 1)?.index ?? first)
            range = selected
        } else if scope == .visibleArea || text.length > Self.writingToolsLimit, let visible = visibleFindRanges().first?.rangeValue {
            let first = text.leaf(containing: visible.location)?.index ?? 0
            leaves = first...(text.leaf(containing: max(NSMaxRange(visible) - 1, visible.location))?.index ?? first)
        }
        let start = text.start(ofLeaf: leaves.lowerBound)
        let end = text.start(ofLeaf: leaves.upperBound) + engine.length(ofLeaf: leaves.upperBound)
        guard end - start <= Self.writingToolsLimit else {
            return nil
        }
        let string = NSMutableAttributedString(string: text.string(in: start..<end))
        for run in writingToolsKeptRuns(in: start..<end) {
            string.addAttribute(.writingToolsExclusion, value: true, range: NSRange(location: run.lowerBound - start, length: run.count))
        }
        // A selection ending at the next block's start takes the break before it, which the context stops short of.
        let whole = NSRange(location: 0, length: end - start)
        let selection = range.map { NSIntersectionRange(NSRange(location: $0.location - start, length: $0.length), whole) } ?? whole
        return (NSWritingToolsCoordinator.Context(attributedString: string, range: selection), leaves.lowerBound)
    }

    /// What Writing Tools must leave alone in `context`, a run of whole blocks' text, as runs of the document's text: a
    /// block without inline text, the line breaks between blocks (Writing Tools drops a break it may change, joining the
    /// text around it), and a paragraph's images, footnote markers, code spans, and source shown as written. Runs that
    /// touch are one.
    func writingToolsKeptRuns(in context: Range<Int>) -> [Range<Int>] {
        guard let document = engine.document, !context.isEmpty, let (first, _) = DocumentText(document).leaf(containing: context.lowerBound) else {
            return []
        }
        let text = DocumentText(document)
        let last = text.leaf(containing: context.upperBound - 1)?.index ?? first
        var runs: [Range<Int>] = []
        func add(_ run: Range<Int>) {
            let run = run.clamped(to: context)
            if let previous = runs.last, previous.upperBound >= run.lowerBound {
                runs[runs.count - 1] = previous.lowerBound..<max(previous.upperBound, run.upperBound)
            } else if !run.isEmpty {
                runs.append(run)
            }
        }
        for leafIndex in first...last {
            let start = text.start(ofLeaf: leafIndex)
            let length = engine.length(ofLeaf: leafIndex)
            // A block whose text the parser measured otherwise than it reads (the parse-time estimate, `InlineMeasure`) has
            // offsets that don't fit its text: it's left alone whole, as one without inline text is.
            guard takesWritingTools(leafIndex), case .inline(let inline) = document.content(at: leafIndex),
                  inline.length == length else {
                add((start - 1)..<(start + length + 1))
                continue
            }
            // The break between two blocks stays too: Writing Tools drops the one ending a paragraph it rewrites, which
            // would join it to the next. Runs go in in order, the break after a block after its spans.
            add((start - 1)..<start)
            for span in inline.spans.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
                switch span.style {
                case .image, .footnoteReference, .code, .raw:
                    add((start + span.range.lowerBound)..<(start + span.range.upperBound))
                default:
                    break
                }
            }
            add((start + length)..<(start + length + 1))
        }
        return runs
    }

    /// `range` of the document's text cut where blocks end: each piece in one block's text and the break after it.
    func blockRanges(in range: NSRange) -> [NSRange] {
        guard let document = engine.document, range.length > 0,
              var (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return [range]
        }
        var pieces: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range), leafIndex < document.leaves.count {
            let end = min(start + engine.length(ofLeaf: leafIndex) + 1, NSMaxRange(range))
            pieces.append(NSRange(location: location, length: end - location))
            location = end
            start += engine.length(ofLeaf: leafIndex) + 1
            leafIndex += 1
        }
        return pieces
    }

    // MARK: - Showing

    /// The lines `range` of the document's text shows on, in the canvas.
    func writingToolsLineRects(for range: NSRange) -> [NSRect] {
        blockRanges(in: range).flatMap { piece -> [NSRect] in
            guard let (view, local) = laidOutText(piece) else {
                return []
            }
            return lineRects(of: local, in: view).map { canvas.convert($0, from: view) }
        }
    }

    /// Hides `range` of the document's text, or dims it, while Writing Tools animates it in its place.
    func hideForWritingTools(_ range: NSRange, dimming: Bool, key: HiddenText.Key) {
        var hidden: [HiddenText] = []
        for piece in blockRanges(in: range) {
            guard let (view, local) = laidOutText(piece), let layoutManager = view.layoutManager, let block = blockID(of: view) else {
                continue
            }
            let colors = Self.temporaryColors(in: local, of: layoutManager)
            layoutManager.addTemporaryAttribute(.foregroundColor, value: dimming ? NSColor.systemGray : NSColor.clear, forCharacterRange: local)
            hidden.append(HiddenText(block: block, range: local, colors: colors))
        }
        writingTools.hidden[key, default: []] += hidden
    }

    /// Shows again what the animation `key` hid, with the colors other animations had given it.
    func showHiddenForWritingTools(key: HiddenText.Key) {
        for text in writingTools.hidden.removeValue(forKey: key) ?? [] {
            guard let view = engine.mounted.values.first(where: { blockID(of: $0.view.textBlock) == text.block })?.view.textBlock,
                  let layoutManager = view.layoutManager else {
                // Shown afresh since, without the color.
                continue
            }
            let range = NSIntersectionRange(text.range, NSRange(location: 0, length: (view.string as NSString).length))
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            for (run, color) in text.colors {
                layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: NSIntersectionRange(run, range))
            }
        }
    }

    func showAllHiddenForWritingTools() {
        for key in Array(writingTools.hidden.keys) {
            showHiddenForWritingTools(key: key)
        }
    }

    /// Images of `range` of the document's text as it shows, one per block laid out with the caret's text, for Writing
    /// Tools to animate in its place; `nil` when none of it is.
    func writingToolsPreviews(of range: NSRange) -> [NSTextPreview]? {
        let previews = blockRanges(in: range).compactMap { piece -> NSTextPreview? in
            laidOutText(piece).flatMap { preview(of: $0.local, in: $0.view.textBlock) }
        }
        return previews.isEmpty ? nil : previews
    }

    /// An image of `rect` of the canvas, as it shows.
    func writingToolsPreview(of rect: NSRect) -> NSTextPreview? {
        let rect = rect.intersection(canvas.bounds).integral
        guard !rect.isEmpty, let rep = canvas.bitmapImageRepForCachingDisplay(in: rect) else {
            return nil
        }
        canvas.cacheDisplay(in: rect, to: rep)
        return rep.cgImage.map { NSTextPreview(snapshotImage: $0, presentationFrame: rect) }
    }

    // MARK: - Laid-out text

    /// `piece`, in one block, as a range of the view showing it, where that block is laid out with the caret's text: a
    /// space or two along from the model's text, when the view shows spaces a save dropped.
    private func laidOutText(_ piece: NSRange) -> (view: TextBlockView, local: NSRange)? {
        guard let document = engine.document, let (leafIndex, start) = DocumentText(document).leaf(containing: piece.location),
              engine.holdsCaret(leafIndex),
              let view = engine.mounted[engine.index.firstItem(ofLeaf: leafIndex)]?.view.textBlock else {
            return nil
        }
        let lower = engine.shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: piece.location - start)).offset
        let last = min(NSMaxRange(piece) - start, engine.length(ofLeaf: leafIndex))
        let upper = engine.shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: last), endingRange: true).offset
        let location = BlockListEngine.viewLocation(lower, in: view)
        let end = BlockListEngine.viewLocation(upper, in: view)
        return end > location ? (view, NSRange(location: location, length: end - location)) : nil
    }

    private func blockID(of view: TextBlockView) -> BlockID? {
        engine.item(of: view).flatMap { item in engine.document.map { $0.leaves[engine.index.leaf(ofItem: item)].id } }
    }

    /// The lines `local` of `view`'s text is on, in `view`.
    private func lineRects(of local: NSRange, in view: TextBlockView) -> [NSRect] {
        guard let layoutManager = view.layoutManager, let container = view.textContainer else {
            return []
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        var rects: [NSRect] = []
        let none = NSRange(location: NSNotFound, length: 0)
        layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: none, in: container) { rect, _ in
            rects.append(rect.offsetBy(dx: view.textContainerOrigin.x, dy: view.textContainerOrigin.y))
        }
        return rects
    }

    /// `local` of `view`'s text drawn alone on a clear image, as it shows (not as an animation hid it), placed in the
    /// canvas, with a rect per line for Writing Tools to move each line by.
    private func preview(of local: NSRange, in view: TextBlockView) -> NSTextPreview? {
        guard let layoutManager = view.layoutManager else {
            return nil
        }
        let lines = lineRects(of: local, in: view)
        let frame = lines.reduce(NSRect.null) { $0.union($1) }.integral
        let scale = window?.backingScaleFactor ?? 2
        guard !frame.isEmpty, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(frame.width * scale), pixelsHigh: Int(frame.height * scale), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let bitmap = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        rep.size = frame.size
        // What an animation hid comes back for the image, and goes again after.
        let colors = Self.temporaryColors(in: local, of: layoutManager)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: local)
        NSGraphicsContext.saveGraphicsState()
        // Flipped, as the view is, so lines draw from the top.
        bitmap.cgContext.translateBy(x: 0, y: frame.height * scale)
        bitmap.cgContext.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap.cgContext, flipped: true)
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        let origin = NSPoint(x: view.textContainerOrigin.x - frame.minX, y: view.textContainerOrigin.y - frame.minY)
        layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin)
        NSGraphicsContext.restoreGraphicsState()
        for (run, color) in colors {
            layoutManager.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: run)
        }
        guard let image = rep.cgImage else {
            return nil
        }
        return NSTextPreview(
            snapshotImage: image,
            presentationFrame: canvas.convert(frame, from: view),
            candidateRects: lines.map { NSValue(rect: canvas.convert($0, from: view)) }
        )
    }

    /// The temporary foreground colors over `range`, run by run.
    private static func temporaryColors(in range: NSRange, of layoutManager: NSLayoutManager) -> [(NSRange, Any)] {
        var colors: [(NSRange, Any)] = []
        var location = range.location
        while location < NSMaxRange(range) {
            var run = NSRange()
            let color = layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: location, longestEffectiveRange: &run, in: range)
            if let color {
                colors.append((run, color))
            }
            location = max(NSMaxRange(run), location + 1)
        }
        return colors
    }
}
