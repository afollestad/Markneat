import AppKit
import MarkneatKit

/// Lays out and draws a footnote's marker: its label as written, smaller than the text around it and raised, in the
/// accent links show in. Its frame is the label's own line, kept within a line of each of the faces the text beside it
/// may be in (`BlockRenderer.applyPresentation`: the block's font, bold, italic, both), so it never makes that line
/// taller: it rises `EditorMetrics.footnoteRise` at most, and less where the label's top would pass the lowest of their
/// ascents rounded down (a top a fraction of a point under the ascent itself still made a heading's line a point
/// taller). A frame reaching down to the text's descent made lines taller too, so a line holding nothing but a marker
/// is shorter than one of text. A line holding only smaller text (a code span's) can still grow toward one of the
/// text's font.
///
/// Among those faces is the one the label's characters fall back to: a family without Latin letters (Al Bayan, Geeza
/// Pro) lays Latin text out in a fallback face with a far lower ascent, which a marker rising to the family's own would
/// make taller. That much is a guess at the line's faces, which only layout knows: in a family for another script, a
/// line of Latin text can still come out a few points taller with a marker (one whose digits the family has, or after
/// other faces were laid out, whatever the cell's own measures). The label is measured in the face its first
/// characters fall back to: a later character in a taller face (`a😀`) draws past the frame, as an accent over a
/// capital does, though the line keeps its height.
///
/// A plain object rather than an `NSTextAttachmentCell`, like `ImageCell`: blocks render and measure off the main actor,
/// where an `NSCell` can't be made.
nonisolated final class FootnoteCell: NSObject, NSTextAttachmentCellProtocol, @unchecked Sendable {
    let label: String
    /// How far the label's baseline sits above the text's.
    let rise: CGFloat
    /// The face the label is measured and drawn in: the block's font, smaller, or the one its first characters fall back to
    /// (later ones draw in their own), made smaller still where it wouldn't fit the line (`fitted`).
    private let font: NSFont
    private let color: NSColor
    private let size: NSSize
    /// The attachment holding this cell, which TextKit may set from any thread laying it out.
    private weak var owner: NSTextAttachment?
    private let ownerLock = NSLock()

    /// `font` is the block's, which the label's size and rise are measured from; `faces`, those the text beside the marker
    /// may be in, whose line it fits too.
    init(label: String, font: NSFont, within faces: [NSFont] = [], color: NSColor) {
        self.label = label
        let range = CFRange(location: 0, length: (label as NSString).length)
        let shown = CTFontCreateForString(font as CTFont, label as CFString, range) as NSFont
        let smaller = NSFont(descriptor: font.fontDescriptor, size: (font.pointSize * EditorMetrics.footnoteScale).rounded()) ?? font
        let fits = faces + [font, shown]
        let ascent = floor(fits.map(\.ascender).min() ?? font.ascender)
        let descent = ceil(fits.map(\.descender).max() ?? font.descender)
        let small = Self.fitted(CTFontCreateForString(smaller as CTFont, label as CFString, range) as NSFont, ascent: ascent, descent: descent)
        self.font = small
        self.color = color
        rise = max(min(font.pointSize * EditorMetrics.footnoteRise, ascent - small.ascender), 0)
        let width = (label as NSString).size(withAttributes: [.font: small]).width
        size = NSSize(width: ceil(width) + 1, height: small.ascender - small.descender)
        super.init()
    }

    /// `font`, made smaller until it reaches no higher than `ascent` above the baseline and no lower than `descent`: a face
    /// taller than the text's even unraised (an emoji's) fits the text's line, within its ascent and descent each rounded
    /// toward the baseline, since a bottom a fraction of a point above the descent still made a line a point taller.
    ///
    /// In steps, since a bitmap face's measures don't scale with its size, each at least half a point smaller, none under a
    /// point, and stopping at one that isn't smaller: a text face whose descent rounds to zero asks for a size of zero,
    /// which `NSFont` takes as the descriptor's own, leaving the face full size, and at a point every step asks for a
    /// point again. A face that can't fit stays the smallest it got, a point at least.
    static func fitted(_ font: NSFont, ascent: CGFloat, descent: CGFloat) -> NSFont {
        var font = font
        while font.ascender > ascent || font.descender < descent {
            let fit = min(ascent / font.ascender, font.descender < 0 ? descent / font.descender : 1)
            let target = min(font.pointSize * fit, font.pointSize - 0.5)
            let size = target.isNaN ? 1 : max(target, 1)
            guard let smaller = NSFont(descriptor: font.fontDescriptor, size: size), smaller.pointSize < font.pointSize else {
                break
            }
            font = smaller
        }
        return font
    }

    /// The marker on the character in `text` at `index`, if one's there.
    static func at(_ index: Int, in text: NSAttributedString) -> FootnoteCell? {
        (text.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment)?.attachmentCell as? FootnoteCell
    }

    /// An attachment drawn by a new cell for the marker labeled `label`.
    static func attachment(label: String, font: NSFont, within faces: [NSFont], color: NSColor) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        let cell = FootnoteCell(label: label, font: font, within: faces, color: color)
        attachment.attachmentCell = cell
        cell.attachment = attachment
        return attachment
    }

    var attachment: NSTextAttachment? {
        get { ownerLock.withLock { owner } }
        set { ownerLock.withLock { owner = newValue } }
    }

    // MARK: Layout

    func cellSize() -> NSSize {
        size
    }

    func cellBaselineOffset() -> NSPoint {
        NSPoint(x: 0, y: rise + font.descender)
    }

    /// No wider than the line: a long label in a narrow column is cut off (`draw(withFrame:in:)`) rather than drawn over
    /// what's beside it.
    func cellFrame(
        for textContainer: NSTextContainer,
        proposedLineFragment lineFrag: NSRect,
        glyphPosition position: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        let available = max(lineFrag.width - 2 * textContainer.lineFragmentPadding, 1)
        return NSRect(origin: cellBaselineOffset(), size: NSSize(width: min(size.width, available), height: size.height))
    }

    // MARK: Drawing

    @MainActor
    func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        // Without `usesLineFragmentOrigin`, the rect's origin is the label's baseline: in the flipped text view, its
        // descent up from the frame's bottom. (Drawn at a point instead, the label would sit where its font's line puts
        // it, which isn't its ascent in every face.) The label is cut off at the rect's width, but not its height: an
        // accent over a capital (`Å`) reaches above the font's ascent.
        let origin = NSPoint(x: cellFrame.minX, y: cellFrame.maxY + font.descender)
        (label as NSString).draw(
            with: NSRect(origin: origin, size: cellFrame.size),
            options: [],
            attributes: [.font: font, .foregroundColor: color]
        )
    }

    @MainActor
    func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int) {
        draw(withFrame: cellFrame, in: controlView)
    }

    @MainActor
    func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }

    @MainActor
    func wantsToTrackMouse() -> Bool {
        false
    }

    @MainActor
    func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView?) {}

    @MainActor
    func trackMouse(with theEvent: NSEvent, in cellFrame: NSRect, of controlView: NSView?, untilMouseUp flag: Bool) -> Bool {
        false
    }

    @MainActor
    func wantsToTrackMouse(for theEvent: NSEvent, in cellFrame: NSRect, of controlView: NSView?, atCharacterIndex charIndex: Int) -> Bool {
        false
    }

    @MainActor
    func trackMouse(
        with theEvent: NSEvent,
        in cellFrame: NSRect,
        of controlView: NSView?,
        atCharacterIndex charIndex: Int,
        untilMouseUp flag: Bool
    ) -> Bool {
        false
    }
}

/// Keeps a footnote's marker on the line of the text it follows. A marker is an attachment, which TextKit takes for a
/// word of its own: a line could end after `text.` and the next start with the marker. Every layout manager that lays
/// out a block's text has this for its delegate, the view's and the ones that measure it (`BlockMeasurer`), which must
/// wrap as the view does. It holds no state, so one serves them all, on whichever thread each lays out.
nonisolated final class FootnoteLineBreaks: NSObject, NSLayoutManagerDelegate, Sendable {
    static let shared = FootnoteLineBreaks()

    func layoutManager(_ layoutManager: NSLayoutManager, shouldBreakLineByWordBeforeCharacterAt charIndex: Int) -> Bool {
        guard let storage = layoutManager.textStorage, charIndex < storage.length,
              let attachment = storage.attribute(.attachment, at: charIndex, effectiveRange: nil) as? NSTextAttachment else {
            return true
        }
        return !(attachment.attachmentCell is FootnoteCell)
    }
}
