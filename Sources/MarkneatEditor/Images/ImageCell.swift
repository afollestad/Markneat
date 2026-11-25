import AppKit
import MarkneatKit

/// What the renderer needs to show images: where they're kept, the document's folder relative sources resolve in, and
/// whether the person has let this document load images from the web.
nonisolated struct ImageContext: Sendable, Equatable {
    let store: ImageStore
    let directory: URL?
    let allowsRemote: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.directory == rhs.directory && lhs.allowsRemote == rhs.allowsRemote
    }
}

/// Lays out and draws one image character. Its size comes from the store whenever TextKit asks, so a block rendered
/// before its image loaded takes the image's size as soon as the list lays it out again, without rendering anew, and an
/// image wider than the line shrinks to it, keeping its shape.
///
/// A plain object rather than an `NSTextAttachmentCell`: that is an `NSCell`, made only on the main actor, while blocks
/// render and measure off it; the protocol's layout methods are nonisolated and only its drawing is the main actor's.
/// Until the image loads (or when it can't, or is a web image the document hasn't been allowed), a rounded placeholder
/// shows its alternative text, or its file name.
nonisolated final class ImageCell: NSObject, NSTextAttachmentCellProtocol, @unchecked Sendable {
    let spec: ImageSpec
    let reference: ImageReference?
    /// `reference.key`, made once: TextKit asks a cell its size again and again, and an inline image's key is a digest.
    let key: String?
    /// A web image this document may not load yet.
    let isBlocked: Bool
    private let store: ImageStore
    private let font: NSFont
    /// The attachment holding this cell, which TextKit may set from any thread laying it out.
    private weak var owner: NSTextAttachment?
    private let ownerLock = NSLock()

    init(spec: ImageSpec, context: ImageContext?, font: NSFont) {
        self.spec = spec
        let reference = context.flatMap { ImageReference(source: spec.source, relativeTo: $0.directory) }
        self.reference = reference
        key = reference?.key
        isBlocked = reference?.isRemote == true && context?.allowsRemote != true
        store = context?.store ?? .shared
        self.font = font
    }

    /// The image on the character in `text` at `index`, if one's there.
    static func at(_ index: Int, in text: NSAttributedString) -> ImageCell? {
        (text.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment)?.attachmentCell as? ImageCell
    }

    /// An attachment drawn by a new cell for `spec`.
    static func attachment(for spec: ImageSpec, context: ImageContext?, font: NSFont) -> NSTextAttachment {
        let attachment = NSTextAttachment()
        let cell = ImageCell(spec: spec, context: context, font: font)
        attachment.attachmentCell = cell
        cell.attachment = attachment
        return attachment
    }

    var attachment: NSTextAttachment? {
        get { ownerLock.withLock { owner } }
        set { ownerLock.withLock { owner = newValue } }
    }

    /// The image's natural size, from its header or its load, when it's allowed.
    var naturalSize: CGSize? {
        guard !isBlocked, let reference else {
            return nil
        }
        return store.naturalSize(of: reference, key: key)
    }

    /// Starts loading the image when it may load and hasn't, or when it's cached smaller than drawn `side` pixels on its
    /// longest side.
    func load(side: Int) {
        if !isBlocked, let reference {
            store.load(reference, key: key, side: side)
        }
    }

    /// As `load(side:)`, for a block shown anew (`ImageStore.load`'s `afresh`) in a line `available` points wide on a
    /// display of `scale`, the side the image shows at known once its size is.
    func loadAfresh(fitting available: CGFloat, scale: CGFloat) {
        if !isBlocked, let reference {
            let fit = ImageFit(width: spec.width, height: spec.height, available: available, scale: scale)
            store.load(reference, key: key, afresh: true, fit: fit)
        }
    }

    /// The size the image shows at in a line `available` points wide: its written size (one side given keeps the image's
    /// shape), or its natural one, no wider than the line.
    func size(fitting available: CGFloat) -> CGSize {
        ImageFit.fitted(ImageFit.size(natural: naturalSize, width: spec.width, height: spec.height) ?? placeholderSize, to: available)
    }

    // MARK: Layout

    func cellSize() -> NSSize {
        size(fitting: .greatestFiniteMagnitude)
    }

    func cellBaselineOffset() -> NSPoint {
        // An image sits on the baseline; the placeholder centers on the text around it, as a word would.
        naturalSize == nil && (spec.width == nil || spec.height == nil) ? NSPoint(x: 0, y: font.descender) : .zero
    }

    func cellFrame(
        for textContainer: NSTextContainer,
        proposedLineFragment lineFrag: NSRect,
        glyphPosition position: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        NSRect(origin: cellBaselineOffset(), size: size(fitting: lineFrag.width - 2 * textContainer.lineFragmentPadding))
    }

    // MARK: Drawing

    @MainActor
    func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let scale = controlView?.window?.backingScaleFactor ?? 2
        // Not loaded yet, let go of under memory pressure since, or decoded smaller than it shows now; a placeholder's
        // frame, its label's width, says nothing of the image's.
        if let natural = naturalSize {
            load(side: ImageFit.side(natural: natural, shown: cellFrame.size, scale: scale))
        } else if !isBlocked, let reference {
            // The image's size isn't known yet, nor the line's width here: the load a block shown anew starts has the
            // line, and this one goes by the image's own size or its written one, worked out from its header.
            let fit = ImageFit(width: spec.width, height: spec.height, available: .greatestFiniteMagnitude, scale: scale)
            store.load(reference, key: key, fit: fit)
        }
        if !isBlocked, let key, let image = store.image(for: key) {
            image.draw(in: cellFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            return
        }
        drawPlaceholder(in: cellFrame)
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

    // MARK: Placeholder

    private static let placeholderInset: CGFloat = 6
    private static let symbolGap: CGFloat = 4

    /// What the placeholder says: the alternative text, or the file's name when there's none.
    private var label: String {
        spec.alt.isEmpty ? (spec.source as NSString).lastPathComponent : spec.alt
    }

    private var symbolSize: CGFloat {
        (font.ascender - font.descender).rounded()
    }

    private var placeholderSize: CGSize {
        let text = (label as NSString).size(withAttributes: [.font: font])
        return CGSize(
            width: ceil(text.width) + symbolSize + Self.symbolGap + 2 * Self.placeholderInset,
            height: ceil(font.ascender - font.descender)
        )
    }

    @MainActor
    private func drawPlaceholder(in frame: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
        let symbolName = isBlocked ? "network.slash" : "photo"
        var left = frame.minX + Self.placeholderInset
        let lineTop = frame.midY - symbolSize / 2
        let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize * 0.8, weight: .regular)
            .applying(.init(hierarchicalColor: .secondaryLabelColor))
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
            let side = min(symbolSize, frame.height)
            let fitted = NSRect(x: left, y: frame.midY - side / 2, width: side, height: side).insetBy(dx: side * 0.1, dy: side * 0.1)
            symbol.draw(in: fitted, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            left += side + Self.symbolGap
        }
        let available = NSRect(x: left, y: lineTop, width: max(frame.maxX - left - Self.placeholderInset, 0), height: symbolSize)
        (label as NSString).draw(
            with: available,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        )
    }
}
