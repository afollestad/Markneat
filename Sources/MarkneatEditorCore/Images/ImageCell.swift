import MarkneatKit
import Synchronization

/// What the renderer needs to show images: where they're kept, the document's folder relative sources resolve in, and
/// whether the person has let this document load images from the web.
nonisolated package struct ImageContext: Sendable, Equatable {
    package let store: ImageStore
    package let directory: URL?
    package let allowsRemote: Bool
    package let goneImages: GoneImageSwitch?

    package init(store: ImageStore, directory: URL?, allowsRemote: Bool, goneImages: GoneImageSwitch? = nil) {
        self.store = store
        self.directory = directory
        self.allowsRemote = allowsRemote
        self.goneImages = goneImages
    }

    package static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.directory == rhs.directory && lhs.allowsRemote == rhs.allowsRemote
            && lhs.goneImages === rhs.goneImages
    }
}

/// Whether a view shows images whose files went since they loaded (`ImageStore.goneImage(for:)`), as a deleted note's
/// does: its images likely went with it. Its cells read it as they draw, so turning it on or off redraws them rather than
/// rendering every block anew: another app's replacing save turns it on and off.
nonisolated package final class GoneImageSwitch: Sendable {
    private let value = Atomic(false)

    package init() {}

    package var isOn: Bool {
        get { value.load(ordering: .relaxed) }
        set { value.store(newValue, ordering: .relaxed) }
    }
}

/// Lays out and draws one image character. Its size comes from the store whenever TextKit asks, so a block rendered
/// before its image loaded takes the image's size as soon as the list lays it out again, without rendering anew, and an
/// image wider than the line shrinks to it, keeping its shape.
///
/// Until the image loads (or when it can't, or is a web image the document hasn't been allowed), a rounded placeholder
/// shows its alternative text, or its file name.
nonisolated package final class ImageCell: AttachmentCell, @unchecked Sendable {
    package let spec: ImageSpec
    package let reference: ImageReference?
    /// `reference.key`, made once: TextKit asks a cell its size again and again, and an inline image's key is a digest.
    package let key: String?
    /// A web image this document may not load yet.
    package let isBlocked: Bool
    private let store: ImageStore
    private let goneImages: GoneImageSwitch?
    private let font: PlatformFont

    package init(spec: ImageSpec, context: ImageContext?, font: PlatformFont) {
        self.spec = spec
        let reference = context.flatMap { ImageReference(source: spec.source, relativeTo: $0.directory) }
        self.reference = reference
        key = reference?.key
        isBlocked = reference?.isRemote == true && context?.allowsRemote != true
        store = context?.store ?? .shared
        goneImages = context?.goneImages
        self.font = font
    }

    /// The image on the character in `text` at `index`, if one's there.
    package static func at(_ index: Int, in text: NSAttributedString) -> ImageCell? {
        AttachmentCell.of(text.attribute(.attachment, at: index, effectiveRange: nil) as? NSTextAttachment) as? ImageCell
    }

    /// An attachment drawn by a new cell for `spec`.
    package static func attachment(for spec: ImageSpec, context: ImageContext?, font: PlatformFont) -> NSTextAttachment {
        ImageCell(spec: spec, context: context, font: font).makeAttachment()
    }

    /// The image's natural size, from its header or its load, when it's allowed.
    package var naturalSize: CGSize? {
        guard !isBlocked, let reference else {
            return nil
        }
        return store.naturalSize(of: reference, key: key)
    }

    /// Starts loading the image when it may load and hasn't, or when it's cached smaller than drawn `side` pixels on its
    /// longest side.
    package func load(side: Int) {
        if !isBlocked, let reference {
            store.load(reference, key: key, side: side)
        }
    }

    /// As `load(side:)`, for a block shown anew (`ImageStore.load`'s `afresh`) in a line `available` points wide on a
    /// display of `scale`, the side the image shows at known once its size is.
    package func loadAfresh(fitting available: CGFloat, scale: CGFloat) {
        if !isBlocked, let reference {
            let fit = ImageFit(width: spec.width, height: spec.height, available: available, scale: scale)
            store.load(reference, key: key, afresh: true, fit: fit)
        }
    }

    /// The size the image shows at in a line `available` points wide: its written size (one side given keeps the image's
    /// shape), or its natural one, no wider than the line.
    package func size(fitting available: CGFloat) -> CGSize {
        ImageFit.fitted(ImageFit.size(natural: naturalSize, width: spec.width, height: spec.height) ?? placeholderSize, to: available)
    }

    // MARK: Layout

    package override func cellSize() -> CGSize {
        size(fitting: .greatestFiniteMagnitude)
    }

    package override func cellBaselineOffset() -> CGPoint {
        // An image sits on the baseline; the placeholder centers on the text around it, as a word would.
        naturalSize == nil && (spec.width == nil || spec.height == nil) ? CGPoint(x: 0, y: font.descender) : .zero
    }

    package override func frame(fitting available: CGFloat) -> CGRect {
        CGRect(origin: cellBaselineOffset(), size: size(fitting: available))
    }

    // MARK: Drawing

    @MainActor
    package override func draw(in cellFrame: CGRect, scale: CGFloat) {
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
        if let image = shownImage {
            image.drawUpright(in: cellFrame)
            return
        }
        drawPlaceholder(in: cellFrame)
    }

    /// The image drawn, if any: none draws a placeholder.
    package var shownImage: PlatformImage? {
        guard !isBlocked, let key else {
            return nil
        }
        return store.image(for: key) ?? (goneImages?.isOn == true ? store.goneImage(for: key) : nil)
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
    private func drawPlaceholder(in frame: CGRect) {
        PlatformColor.quaternarySystemFill.setFill()
        PlatformBezierPath.rounded(frame, radius: 4).fill()
        let symbolName = isBlocked ? "network.slash" : "photo"
        var left = frame.minX + Self.placeholderInset
        let lineTop = frame.midY - symbolSize / 2
        if let symbol = PlatformImage.symbol(symbolName, pointSize: font.pointSize * 0.8, color: .secondaryLabelColor) {
            let side = min(symbolSize, frame.height)
            let fitted = CGRect(x: left, y: frame.midY - side / 2, width: side, height: side).insetBy(dx: side * 0.1, dy: side * 0.1)
            symbol.drawUpright(in: fitted)
            left += side + Self.symbolGap
        }
        let available = CGRect(x: left, y: lineTop, width: max(frame.maxX - left - Self.placeholderInset, 0), height: symbolSize)
        (label as NSString).draw(
            with: available,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
            attributes: [.font: font, .foregroundColor: PlatformColor.secondaryLabelColor],
            context: nil
        )
    }
}
