// The target's one platform switch: everything else here is written once, against these names.
import SwiftUI

#if os(macOS)
// Exported so the target's other files see the text system without an `#if` of their own.
@_exported import AppKit

public typealias PlatformFont = NSFont
public typealias PlatformFontDescriptor = NSFontDescriptor
public typealias PlatformColor = NSColor
public typealias PlatformImage = NSImage
public typealias PlatformBezierPath = NSBezierPath
public typealias PlatformMenuItem = NSMenuItem
public typealias PlatformView = NSView
public typealias PlatformEditActions = NSTextStorageEditActions

extension PlatformImage {
    nonisolated static func make(cgImage: CGImage, size: CGSize) -> PlatformImage {
        PlatformImage(cgImage: cgImage, size: size)
    }

    nonisolated static func make(contentsOf url: URL) -> PlatformImage? {
        PlatformImage(contentsOf: url)
    }

    /// A symbol `pointSize` tall in `color`.
    nonisolated static func symbol(_ name: String, pointSize: CGFloat, color: PlatformColor) -> PlatformImage? {
        let configuration = SymbolConfiguration(pointSize: pointSize, weight: .regular).applying(.init(hierarchicalColor: color))
        return PlatformImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }

    /// Draws the image right side up in `rect` of a flipped view.
    func drawUpright(in rect: CGRect) {
        // `NSImage` keeps a bitmap of all of a vector image it draws, however little shows: over 1 GB for an SVG that a note
        // makes tall, though quicker for an ordinary one. Its representation (one with no pixels) draws only what shows.
        guard rect.width * rect.height > 1_000_000, let vector = representations.first, vector.pixelsWide == 0,
              let context = NSGraphicsContext.current, context.isFlipped else {
            return draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        if context.cgContext.boundingBoxOfClipPath.intersects(rect) {
            let turned = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.minY + rect.maxY) // Its own inverse.
            context.cgContext.concatenate(turned)
            vector.draw(in: rect)
            context.cgContext.concatenate(turned)
        }
    }
}

extension PlatformBezierPath {
    nonisolated static func rounded(_ rect: CGRect, radius: CGFloat) -> PlatformBezierPath {
        PlatformBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }
}

extension PlatformColor {
    /// `light` or `dark` as the appearance it's drawn in is. AppKit resolves it on whatever thread draws.
    nonisolated static func dynamic(light: PlatformColor, dark: PlatformColor) -> PlatformColor {
        PlatformColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        }
    }

    nonisolated static func srgb(red: CGFloat, green: CGFloat, blue: CGFloat) -> PlatformColor {
        PlatformColor(srgbRed: red, green: green, blue: blue, alpha: 1)
    }

    /// The color as it resolves in the light or dark appearance.
    func cgColor(dark: Bool) -> CGColor {
        var resolved = cgColor
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = cgColor
        }
        return resolved
    }
}

/// Runs `draw` with the current graphics context's state saved, and restores it after.
func savingGraphicsState(_ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    draw()
}

extension View {
    /// Runs `action` on Esc.
    func onEscape(perform action: @escaping () -> Void) -> some View {
        onExitCommand(perform: action)
    }

    /// A field a web address is typed in: the Mac's keyboard has nothing to change for one.
    func addressField() -> some View {
        self
    }
}

extension Color {
    nonisolated package init(platform color: PlatformColor) {
        self.init(nsColor: color)
    }
}

/// Lays out and draws one attachment character (`ImageCell`, `FootnoteCell`). A plain object rather than an
/// `NSTextAttachmentCell`: that is an `NSCell`, made only on the main actor, while blocks render and measure off it; the
/// protocol's layout methods are nonisolated and only its drawing is the main actor's.
nonisolated package class AttachmentCell: NSObject, NSTextAttachmentCellProtocol, @unchecked Sendable {
    /// The attachment holding this cell, which TextKit may set from any thread laying it out.
    private weak var owner: NSTextAttachment?
    private let ownerLock = NSLock()

    /// A new attachment this cell draws.
    final func makeAttachment() -> NSTextAttachment {
        let attachment = NSTextAttachment()
        attachment.attachmentCell = self
        self.attachment = attachment
        return attachment
    }

    /// The cell drawing `attachment`, when it's one of these.
    package static func of(_ attachment: NSTextAttachment?) -> AttachmentCell? {
        attachment?.attachmentCell as? AttachmentCell
    }

    package final var attachment: NSTextAttachment? {
        get { ownerLock.withLock { owner } }
        set { ownerLock.withLock { owner = newValue } }
    }

    // MARK: What each cell says

    package func cellSize() -> CGSize {
        .zero
    }

    package func cellBaselineOffset() -> CGPoint {
        .zero
    }

    /// Its frame in a line `available` points wide past the container's padding, its origin the baseline offset.
    func frame(fitting available: CGFloat) -> CGRect {
        CGRect(origin: cellBaselineOffset(), size: cellSize())
    }

    /// Draws into `frame` of a flipped view on a display of `scale`.
    @MainActor
    func draw(in frame: CGRect, scale: CGFloat) {}

    // MARK: NSTextAttachmentCellProtocol

    package final func cellFrame(
        for textContainer: NSTextContainer,
        proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint,
        characterIndex charIndex: Int
    ) -> CGRect {
        frame(fitting: lineFrag.width - 2 * textContainer.lineFragmentPadding)
    }

    @MainActor
    package final func draw(withFrame cellFrame: CGRect, in controlView: NSView?) {
        draw(in: cellFrame, scale: controlView?.window?.backingScaleFactor ?? 2)
    }

    @MainActor
    package final func draw(withFrame cellFrame: CGRect, in controlView: NSView?, characterIndex charIndex: Int) {
        draw(withFrame: cellFrame, in: controlView)
    }

    @MainActor
    package final func draw(withFrame cellFrame: CGRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }

    @MainActor
    package final func wantsToTrackMouse() -> Bool {
        false
    }

    @MainActor
    package final func highlight(_ flag: Bool, withFrame cellFrame: CGRect, in controlView: NSView?) {}

    @MainActor
    package final func trackMouse(with theEvent: NSEvent, in cellFrame: CGRect, of controlView: NSView?, untilMouseUp flag: Bool) -> Bool {
        false
    }

    @MainActor
    package final func wantsToTrackMouse(for event: NSEvent, in cellFrame: CGRect, of controlView: NSView?, atCharacterIndex charIndex: Int) -> Bool {
        false
    }

    @MainActor
    package final func trackMouse(
        with theEvent: NSEvent,
        in cellFrame: CGRect,
        of controlView: NSView?,
        atCharacterIndex charIndex: Int,
        untilMouseUp flag: Bool
    ) -> Bool {
        false
    }
}
package typealias WritingToolsCoordinator = NSWritingToolsCoordinator
package typealias WritingToolsPreview = [NSTextPreview]

extension [NSTextPreview] {
    static func make(_ pieces: [TextImage], scale: CGFloat, in view: NSView) -> Self? {
        pieces.map { NSTextPreview(snapshotImage: $0.image, presentationFrame: $0.frame, candidateRects: $0.lines.map { NSValue(rect: $0) }) }
    }
}

extension NSWritingToolsCoordinator.TextAnimation {
    /// The text after an insertion, moving aside as it goes in.
    var movesRest: Bool {
        self == .translate
    }

    var dims: Bool {
        self == .anticipateInactive
    }
}

extension WritingToolsSession {
    /// An image of `rect` of the canvas, as it shows.
    @objc package func writingToolsCoordinator(
        _ writingToolsCoordinator: NSWritingToolsCoordinator,
        requestsPreviewFor rect: NSRect,
        in context: NSWritingToolsCoordinator.Context,
        completion: @escaping (NSTextPreview?) -> Void
    ) {
        let canvas = writingToolsCoordinator.view
        let rect = rect.intersection(canvas?.bounds ?? .zero).integral
        guard let canvas, !rect.isEmpty, let rep = canvas.bitmapImageRepForCachingDisplay(in: rect) else {
            completion(nil)
            return
        }
        canvas.cacheDisplay(in: rect, to: rep)
        completion(rep.cgImage.map { NSTextPreview(snapshotImage: $0, presentationFrame: rect) })
    }
}

/// Runs `draw` with `context` as the current graphics context, flipped as a view is; `NSApp`'s appearance is `view`'s.
func drawing(into context: CGContext, as view: NSView?, _ draw: () -> Void) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    draw()
    NSGraphicsContext.restoreGraphicsState()
}

extension EditorTheme {
    /// Sized for a pointer: the header's tag pills are a finger's size on iOS.
    nonisolated static let sizesForTouch = false
}
#else
@_exported import UIKit

public typealias PlatformFont = UIFont
public typealias PlatformFontDescriptor = UIFontDescriptor
public typealias PlatformColor = UIColor
public typealias PlatformImage = UIImage
public typealias PlatformBezierPath = UIBezierPath
public typealias PlatformMenuItem = UIMenuElement
public typealias PlatformView = UIView
public typealias PlatformEditActions = NSTextStorage.EditActions

// The Mac's names for what the shared code reads that UIKit names otherwise, or lacks.
extension PlatformColor {
    /// Public, as `EditorTheme`'s default accent.
    nonisolated public static var controlAccentColor: UIColor { .tintColor }
    nonisolated static var labelColor: UIColor { .label }
    nonisolated static var secondaryLabelColor: UIColor { .secondaryLabel }
    nonisolated static var tertiaryLabelColor: UIColor { .tertiaryLabel }
    nonisolated static var quaternaryLabelColor: UIColor { .quaternaryLabel }
    nonisolated static var linkColor: UIColor { .link }
    nonisolated static var selectedTextBackgroundColor: UIColor { .tintColor.withAlphaComponent(0.3) }
    nonisolated static var unemphasizedSelectedTextBackgroundColor: UIColor { .systemFill }
    nonisolated package static var separatorColor: UIColor { .separator }

    nonisolated static func dynamic(light: UIColor, dark: UIColor) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        }
    }

    nonisolated static func srgb(red: CGFloat, green: CGFloat, blue: CGFloat) -> UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: 1)
    }

    func cgColor(dark: Bool) -> CGColor {
        resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).cgColor
    }
}

extension PlatformFontDescriptor.SymbolicTraits {
    nonisolated static let bold = traitBold
    nonisolated static let italic = traitItalic
}

extension NSAttributedString.Key {
    nonisolated static let toolTip = NSAttributedString.Key("NSToolTip")
}

extension NSAttributedString {
    nonisolated func rtf(from range: NSRange, documentAttributes: [DocumentAttributeKey: Any]) -> Data? {
        try? data(from: range, documentAttributes: documentAttributes)
    }
}

extension NSLayoutManager {
    nonisolated func defaultLineHeight(for font: UIFont) -> CGFloat {
        font.lineHeight
    }
}

extension NSTextTable.LayoutAlgorithm {
    nonisolated static let fixedLayoutAlgorithm = fixed
}

extension NSTextBlock.ValueType {
    nonisolated static let absoluteValueType = absolute
}

extension CGRectEdge {
    nonisolated static let minX = minXEdge
    nonisolated static let maxX = maxXEdge
    nonisolated static let minY = minYEdge
    nonisolated static let maxY = maxYEdge
}

extension NSTextBlock {
    /// Each edge's own width needs iOS 27; before it, every edge takes the sides'.
    nonisolated func setWidth(_ width: CGFloat, type: ValueType, for layer: Layer, edge: CGRectEdge) {
        if #available(iOS 27, *) {
            setWidth(width, type: type, for: layer, rectEdge: edge)
        } else if edge == .minX {
            setWidth(width, type: type, for: layer)
        }
    }
}

extension PlatformImage {
    nonisolated static func make(cgImage: CGImage, size: CGSize) -> PlatformImage {
        PlatformImage(cgImage: cgImage, scale: size.width > 0 ? CGFloat(cgImage.width) / size.width : 1, orientation: .up)
    }

    nonisolated static func make(contentsOf url: URL) -> PlatformImage? {
        PlatformImage(contentsOfFile: url.path)
    }

    nonisolated static func symbol(_ name: String, pointSize: CGFloat, color: PlatformColor) -> PlatformImage? {
        PlatformImage(systemName: name, withConfiguration: SymbolConfiguration(pointSize: pointSize))?
            .withTintColor(color, renderingMode: .alwaysOriginal)
    }

    func drawUpright(in rect: CGRect) {
        draw(in: rect)
    }
}

extension PlatformBezierPath {
    nonisolated static func rounded(_ rect: CGRect, radius: CGFloat) -> PlatformBezierPath {
        PlatformBezierPath(roundedRect: rect, cornerRadius: radius)
    }
}

func savingGraphicsState(_ draw: () -> Void) {
    let context = UIGraphicsGetCurrentContext()
    context?.saveGState()
    defer { context?.restoreGState() }
    draw()
}

extension View {
    func onEscape(perform action: @escaping () -> Void) -> some View {
        onKeyPress(.escape) {
            action()
            return .handled
        }
    }

    func addressField() -> some View {
        keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

extension Color {
    nonisolated package init(platform color: PlatformColor) {
        self.init(uiColor: color)
    }
}

/// Lays out and draws one attachment character (`ImageCell`, `FootnoteCell`), through the attachment UIKit asks.
nonisolated package class AttachmentCell: NSObject, @unchecked Sendable {
    final func makeAttachment() -> NSTextAttachment {
        CellAttachment(cell: self)
    }

    package static func of(_ attachment: NSTextAttachment?) -> AttachmentCell? {
        (attachment as? CellAttachment)?.cell
    }

    package func cellSize() -> CGSize {
        .zero
    }

    package func cellBaselineOffset() -> CGPoint {
        .zero
    }

    func frame(fitting available: CGFloat) -> CGRect {
        CGRect(origin: cellBaselineOffset(), size: cellSize())
    }

    @MainActor
    func draw(in frame: CGRect, scale: CGFloat) {}
}

private nonisolated final class CellAttachment: NSTextAttachment, @unchecked Sendable {
    let cell: AttachmentCell

    init(cell: AttachmentCell) {
        self.cell = cell
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func attachmentBounds(
        for textContainer: NSTextContainer?,
        proposedLineFragment lineFrag: CGRect,
        glyphPosition position: CGPoint,
        characterIndex charIndex: Int
    ) -> CGRect {
        cell.frame(fitting: lineFrag.width - 2 * (textContainer?.lineFragmentPadding ?? 0))
    }

    override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? {
        let cell = cell
        // UIKit's text views draw on the main thread.
        return MainActor.assumeIsolated {
            let format = UIGraphicsImageRendererFormat.preferred()
            // Drawn whole, however little of it shows: a tall one takes over 1 GB at full scale, which iOS ends the app for.
            format.scale = min(format.scale, (16_000_000 / max(imageBounds.width * imageBounds.height, 1)).squareRoot())
            return UIGraphicsImageRenderer(size: imageBounds.size, format: format).image { _ in
                cell.draw(in: CGRect(origin: .zero, size: imageBounds.size), scale: format.scale)
            }
        }
    }
}
package typealias WritingToolsCoordinator = UIWritingToolsCoordinator
package typealias WritingToolsPreview = UITargetedPreview

extension NSAttributedString.Key {
    static var writingToolsExclusion: Self {
        .writingToolsExclusionAttributeName
    }
}

extension UITargetedPreview {
    /// One preview of `pieces` in `view` (the canvas), each piece's image where it shows: UIKit takes one per animation.
    static func make(_ pieces: [TextImage], scale: CGFloat, in view: UIView) -> UITargetedPreview? {
        let frame = pieces.reduce(CGRect.null) { $0.union($1.frame) }
        // UIKit throws for a target outside a window.
        guard view.window != nil, let image = drawnImage(size: frame.size, scale: scale, as: view, {
            for piece in pieces {
                UIImage(cgImage: piece.image).draw(in: piece.frame.offsetBy(dx: -frame.minX, dy: -frame.minY))
            }
        }) else {
            return nil
        }
        let shown = UIImageView(image: UIImage(cgImage: image, scale: scale, orientation: .up))
        shown.frame = CGRect(origin: .zero, size: frame.size)
        let lines = pieces.flatMap(\.lines).map { NSValue(cgRect: $0.offsetBy(dx: -frame.minX, dy: -frame.minY)) }
        let parameters = UIPreviewParameters(textLineRects: lines)
        parameters.backgroundColor = .clear
        let target = UIPreviewTarget(container: view, center: CGPoint(x: frame.midX, y: frame.midY))
        return UITargetedPreview(view: shown, parameters: parameters, target: target)
    }
}

extension UIWritingToolsCoordinator.TextAnimation {
    var movesRest: Bool { false }
    var dims: Bool { false }
}

/// Runs `draw` with `context` current, colors resolving as in `view`: outside a draw pass, the current traits needn't be its.
func drawing(into context: CGContext, as view: UIView?, _ draw: () -> Void) {
    (view?.traitCollection ?? .current).performAsCurrent {
        UIGraphicsPushContext(context)
        draw()
        UIGraphicsPopContext()
    }
}

extension EditorTheme {
    nonisolated static let sizesForTouch = true
}
#endif
