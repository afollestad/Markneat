/// Draws an image's resize outline and handle (`BlockListEngine+ImageResize.swift`) the same in both apps, into the
/// current graphics context of a flipped view in the canvas's coordinates.
package enum ImageResizePainter {
    /// The outline around `target`, dashed around `preview`, the size a drag would give it, with that size written in
    /// its corner, and the handle at its bottom right.
    package static func draw(_ target: ImageResizeTarget, preview: CGRect?, accent: PlatformColor) {
        let shown = preview ?? target.rect
        let outline = PlatformBezierPath(rect: shown.insetBy(dx: -1, dy: -1))
        outline.lineWidth = 2
        if preview != nil {
            outline.setLineDash([4, 3], count: 2, phase: 0)
        }
        accent.setStroke()
        outline.stroke()
        if let preview {
            drawSizeLabel(for: preview, accent: accent)
        }
        let side = ImageResizeTarget.handleSide
        let knob = PlatformBezierPath.rounded(CGRect(x: shown.maxX - side / 2, y: shown.maxY - side / 2, width: side, height: side), radius: 2)
        accent.setFill()
        knob.fill()
        PlatformColor.white.setStroke()
        knob.lineWidth = 1.5
        knob.stroke()
    }

    /// What drawing an outline around each of `outlines` and a size label in each of `labels` (previews) covers.
    package static func dirtyRects(outlines: [CGRect?], labels: [CGRect?]) -> [CGRect] {
        let reach = ImageResizeTarget.handleSide + 4
        return outlines.compactMap(\.self).map { $0.insetBy(dx: -reach, dy: -reach) }
            + labels.compactMap(\.self).map { CGRect(x: $0.minX, y: $0.minY, width: 160, height: 40) }
    }

    /// "320 × 160", on the accent, inside the preview's top-left corner.
    private static func drawSizeLabel(for rect: CGRect, accent: PlatformColor) {
        let text = "\(Int(rect.width)) × \(Int(rect.height))" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: PlatformFont.monospacedDigitSystemFont(ofSize: PlatformFont.smallSystemFontSize, weight: .medium),
            .foregroundColor: PlatformColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let label = CGRect(x: rect.minX + 6, y: rect.minY + 6, width: ceil(size.width) + 10, height: ceil(size.height) + 4)
        accent.setFill()
        PlatformBezierPath.rounded(label, radius: 4).fill()
        text.draw(at: CGPoint(x: label.minX + 5, y: label.minY + 2), withAttributes: attributes)
    }
}
