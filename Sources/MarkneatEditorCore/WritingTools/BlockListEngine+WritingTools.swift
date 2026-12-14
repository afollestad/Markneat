import Foundation
import MarkneatKit

/// What Writing Tools (`WritingToolsSession`) reads and shows of the rendered document: its contexts, in `DocumentText`'s
/// offsets, and where their text is on screen, for its marks and animations. Only blocks laid out with the caret's text
/// have lines to mark or animate; Writing Tools still changes the text of any others in its context.
extension BlockListEngine {
    /// The most text one context holds, in UTF-16 units: Writing Tools reads a few pages at once, and a whole large
    /// document gathered for it would take seconds. A document longer than this gives the text on screen instead.
    static let writingToolsLimit = 200_000

    /// Whether Writing Tools can change leaf `leafIndex`'s text: inline text shown whole. Others are in its contexts
    /// only as excluded text.
    func takesWritingTools(_ leafIndex: Int) -> Bool {
        guard let document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return false
        }
        let leaf = document.leaves[leafIndex]
        switch leaf.kind {
        case .paragraph, .heading, .empty:
            return segmented[leaf.id] == nil
        default:
            return false
        }
    }

    // MARK: - Contexts

    /// The context for `scope`, with the index of its first block: the whole blocks the selection touches, with the
    /// selection as its range, or the blocks on screen, or the whole document (as for a caret alone, which Writing
    /// Tools works through whole).
    func writingToolsContext(for scope: WritingToolsCoordinator.ContextScope) -> (context: WritingToolsCoordinator.Context, first: Int)? {
        guard let document, index.count > 0 else {
            return nil
        }
        let text = DocumentText(document)
        let selected = selectedDocumentRange()
        var leaves = 0...(document.leaves.count - 1)
        var range: NSRange?
        if scope == .userSelection, selected.length > 0 {
            let first = text.leaf(containing: selected.location)?.index ?? 0
            leaves = first...(text.leaf(containing: NSMaxRange(selected) - 1)?.index ?? first)
            range = selected
        } else if scope == .visibleArea || text.length > Self.writingToolsLimit, let visible = findRange(showingIn: host.viewport) {
            let first = text.leaf(containing: visible.location)?.index ?? 0
            leaves = first...(text.leaf(containing: max(NSMaxRange(visible) - 1, visible.location))?.index ?? first)
        }
        let start = text.start(ofLeaf: leaves.lowerBound)
        let end = text.start(ofLeaf: leaves.upperBound) + length(ofLeaf: leaves.upperBound)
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
        return (WritingToolsCoordinator.Context(attributedString: string, range: selection), leaves.lowerBound)
    }

    /// What Writing Tools must leave alone in `context`, a run of whole blocks' text, as runs of the document's text: a
    /// block without inline text, the line breaks between blocks (Writing Tools drops a break it may change, joining the
    /// text around it), and a paragraph's images, footnote markers, code spans, and source shown as written. Runs that
    /// touch are one.
    package func writingToolsKeptRuns(in context: Range<Int>) -> [Range<Int>] {
        guard let document, !context.isEmpty, let (first, _) = DocumentText(document).leaf(containing: context.lowerBound) else {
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
            let length = length(ofLeaf: leafIndex)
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
        guard let document, range.length > 0, var (leafIndex, start) = DocumentText(document).leaf(containing: range.location) else {
            return [range]
        }
        var pieces: [NSRange] = []
        var location = range.location
        while location < NSMaxRange(range), leafIndex < document.leaves.count {
            let end = min(start + length(ofLeaf: leafIndex) + 1, NSMaxRange(range))
            pieces.append(NSRange(location: location, length: end - location))
            location = end
            start += length(ofLeaf: leafIndex) + 1
            leafIndex += 1
        }
        return pieces
    }

    // MARK: - Showing

    /// The lines `range` of the document's text shows on, in the canvas.
    package func writingToolsLineRects(for range: NSRange) -> [CGRect] {
        blockRanges(in: range).flatMap { piece -> [CGRect] in
            guard let (view, local) = laidOutText(piece) else {
                return []
            }
            return Self.lineRects(of: local, in: view).map { view.canvasRect(fromView: $0) }
        }
    }

    /// Hides `range` of the document's text, or dims it, while Writing Tools animates it in its place.
    func hideForWritingTools(_ range: NSRange, dimming: Bool, key: HiddenText.Key) {
        for piece in blockRanges(in: range) {
            guard let (view, local) = laidOutText(piece), let block = blockID(of: view) else {
                continue
            }
            let text = HiddenText(block: block, range: local, view: view, version: view.textVersion, look: dimming ? .dimmed : .hidden)
            writingTools.hidden[key, default: []].append(text)
            showWritingToolsLooks(in: view)
        }
    }

    /// Shows again what the animation `key` hid, where no other animation still hides it.
    func showHiddenForWritingTools(key: HiddenText.Key) {
        for block in Set((writingTools.hidden.removeValue(forKey: key) ?? []).map(\.block)) {
            // Gone means shown afresh since, without the look.
            if let view = mounted.values.first(where: { blockID(of: $0.view) == block })?.view {
                showWritingToolsLooks(in: view)
            }
        }
    }

    func showAllHiddenForWritingTools() {
        let blocks = Set(writingTools.hidden.values.joined().map(\.block))
        writingTools.hidden = [:]
        for view in mounted.values.map(\.view) where blockID(of: view).map(blocks.contains) == true {
            view.setAnimationLook(nil, in: NSRange(location: 0, length: (view.string as NSString).length))
        }
    }

    /// Gives `view` the looks of every animation under way over its text as it is, hiding over dimming: animations
    /// overlap, and finish in any order. A run hidden before the view's text changed (a change Writing Tools made, or
    /// another block shown) is in other offsets, and shows.
    private func showWritingToolsLooks(in view: any BlockTextHosting) {
        let whole = NSRange(location: 0, length: (view.string as NSString).length)
        view.setAnimationLook(nil, in: whole)
        let texts = writingTools.hidden.values.joined().filter { $0.view === view && $0.version == view.textVersion }
        for look in [AnimationLook.dimmed, .hidden] {
            for text in texts where text.look == look {
                view.setAnimationLook(look, in: NSIntersectionRange(text.range, whole))
            }
        }
    }

    /// Images of `range` of the document's text as it shows, from each block laid out with the caret's text, for Writing
    /// Tools to animate in its place (`WritingToolsPreview.make`); `nil` when none of it is.
    func writingToolsPreviews(of range: NSRange) -> WritingToolsPreview? {
        let pieces = blockRanges(in: range).compactMap { piece -> TextImage? in
            laidOutText(piece).flatMap { image(of: $0.local, in: $0.view) }
        }
        guard !pieces.isEmpty, let canvas = writingTools.coordinator?.view else {
            return nil
        }
        return WritingToolsPreview.make(pieces, scale: host.displayScale, in: canvas)
    }

    // MARK: - Laid-out text

    /// `piece`, in one block, as a range of the view showing it, where that block is laid out with the caret's text: a
    /// space or two along from the model's text, when the view shows spaces a save dropped.
    private func laidOutText(_ piece: NSRange) -> (view: any BlockTextHosting, local: NSRange)? {
        guard let document, let (leafIndex, start) = DocumentText(document).leaf(containing: piece.location), holdsCaret(leafIndex),
              let view = mounted[index.firstItem(ofLeaf: leafIndex)]?.view else {
            return nil
        }
        let lower = shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: piece.location - start)).offset
        let last = min(NSMaxRange(piece) - start, length(ofLeaf: leafIndex))
        let upper = shownPosition(ofModel: DocumentPosition(index: leafIndex, offset: last), endingRange: true).offset
        let location = Self.viewLocation(lower, in: view)
        let end = Self.viewLocation(upper, in: view)
        return end > location ? (view, NSRange(location: location, length: end - location)) : nil
    }

    private func blockID(of view: any BlockTextHosting) -> BlockID? {
        item(of: view).flatMap { item in document.map { $0.leaves[index.leaf(ofItem: item)].id } }
    }

    /// The lines `local` of `view`'s text is on, in `view`.
    private static func lineRects(of local: NSRange, in view: any BlockTextHosting) -> [CGRect] {
        guard let layoutManager = view.blockLayoutManager, let container = view.blockTextContainer else {
            return []
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        var rects: [CGRect] = []
        let none = NSRange(location: NSNotFound, length: 0)
        layoutManager.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: none, in: container) { rect, _ in
            rects.append(rect.offsetBy(dx: view.textOrigin.x, dy: view.textOrigin.y))
        }
        return rects
    }

    /// `local` of `view`'s text drawn alone on a clear image, as it shows (not as an animation hid it), placed in the
    /// canvas, with a rect per line for Writing Tools to move each line by.
    private func image(of local: NSRange, in view: any BlockTextHosting) -> TextImage? {
        guard let layoutManager = view.blockLayoutManager else {
            return nil
        }
        let lines = Self.lineRects(of: local, in: view)
        let frame = lines.reduce(CGRect.null) { $0.union($1) }.integral
        guard !frame.isEmpty else {
            return nil
        }
        // What an animation hid comes back for the image, and goes again after.
        view.setAnimationLook(nil, in: local)
        defer {
            showWritingToolsLooks(in: view)
        }
        let glyphs = layoutManager.glyphRange(forCharacterRange: local, actualCharacterRange: nil)
        let origin = CGPoint(x: view.textOrigin.x - frame.minX, y: view.textOrigin.y - frame.minY)
        let draw = { layoutManager.drawGlyphs(forGlyphRange: glyphs, at: origin) }
        guard let image = drawnImage(size: frame.size, scale: host.displayScale, as: writingTools.coordinator?.view, draw) else {
            return nil
        }
        return TextImage(image: image, frame: view.canvasRect(fromView: frame), lines: lines.map { view.canvasRect(fromView: $0) })
    }
}

/// How Writing Tools shows text it animates in its own image's place, over the text's own colors.
package enum AnimationLook {
    case hidden
    /// Waiting on results, not actively.
    case dimmed
}

/// Text drawn for Writing Tools' animations, in the canvas: its image, where it goes, and its lines.
struct TextImage {
    let image: CGImage
    let frame: CGRect
    let lines: [CGRect]
}

/// What `draw` draws into the current context, its origin at the top left, on a clear image `size` points large, its
/// colors as in `view`.
func drawnImage(size: CGSize, scale: CGFloat, as view: PlatformView?, _ draw: () -> Void) -> CGImage? {
    guard let context = CGContext(
        data: nil, width: Int((size.width * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }
    context.translateBy(x: 0, y: size.height * scale)
    context.scaleBy(x: scale, y: -scale)
    drawing(into: context, as: view, draw)
    return context.makeImage()
}
