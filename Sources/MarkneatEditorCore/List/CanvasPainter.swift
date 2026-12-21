/// Draws what the list's canvas shows around its blocks, the same in both apps: into the current graphics context of a
/// flipped view, `dirtyRect` the part to draw.
package enum CanvasPainter {
    /// Container chrome beside the blocks.
    package static func draw(_ chrome: [BlockChrome], in dirtyRect: CGRect, theme: EditorTheme) {
        let markerFont = theme.markerFont
        for item in chrome {
            switch item {
            case .quoteBar(let rect):
                guard rect.intersects(dirtyRect) else {
                    continue
                }
                PlatformColor.tertiaryLabelColor.setFill()
                PlatformBezierPath.rounded(rect, radius: rect.width / 2).fill()
            case let .marker(text, trailing, baseline):
                let attributes: [NSAttributedString.Key: Any] = [.font: markerFont, .foregroundColor: PlatformColor.secondaryLabelColor]
                let string = text as NSString
                let size = string.size(withAttributes: attributes)
                let origin = CGPoint(x: trailing - size.width, y: baseline - markerFont.ascender)
                guard CGRect(origin: origin, size: size).intersects(dirtyRect) else {
                    continue
                }
                string.draw(at: origin, withAttributes: attributes)
            case let .checkbox(rect, checked, _, _):
                if rect.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
                    drawCheckbox(rect, checked: checked, accent: theme.accent)
                }
            }
        }
    }

    /// The selection, behind the blocks, as a text view draws its own: emphasized while `isActive`.
    package static func drawHighlight(_ highlight: SelectionHighlight, isActive: Bool, blockRadius: CGFloat, in dirtyRect: CGRect) {
        switch highlight {
        case .none:
            break
        case .text(let rects):
            SelectionOverlay.textColor(isActive: isActive).setFill()
            for rect in rects where rect.intersects(dirtyRect) {
                PlatformBezierPath(rect: rect).fill()
            }
        case .blocks(let rect):
            guard rect.intersects(dirtyRect) else {
                return
            }
            SelectionOverlay.blockColor(isActive: isActive).setFill()
            PlatformBezierPath.rounded(rect, radius: blockRadius).fill()
        }
    }

    /// Each match outlined, as a text view outlines incremental search's matches: the finder's own highlight is a yellow
    /// fill, which dark mode's light text can't be read on.
    package static func drawFindOutlines(_ rects: [CGRect], in dirtyRect: CGRect) {
        guard !rects.isEmpty else {
            return
        }
        PlatformColor.labelColor.withAlphaComponent(0.8).setStroke()
        for rect in rects where rect.insetBy(dx: -4, dy: -4).intersects(dirtyRect) {
            let outline = PlatformBezierPath.rounded(rect.insetBy(dx: -1.5, dy: 0.5), radius: 3)
            outline.lineWidth = 1.5
            outline.stroke()
        }
    }

    /// A block's move handle: six dots, in two columns, brighter on a backing while `isHot`.
    package static func drawHandle(_ rect: CGRect, isHot: Bool) {
        if isHot {
            PlatformColor.quaternaryLabelColor.setFill()
            PlatformBezierPath.rounded(rect, radius: 3).fill()
        }
        (isHot ? PlatformColor.secondaryLabelColor : PlatformColor.tertiaryLabelColor).setFill()
        let dot = max((rect.width * 0.22).rounded(), 2)
        for column in [rect.midX - dot * 1.2, rect.midX + dot * 0.2] {
            for row in -1...1 {
                let center = CGPoint(x: column + dot / 2, y: rect.midY + CGFloat(row) * dot * 1.8)
                PlatformBezierPath(ovalIn: CGRect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot)).fill()
            }
        }
    }

    /// A line in the accent, with a ring at its leading end, where a dragged block would drop.
    package static func drawDropIndicator(_ rect: CGRect, accent: PlatformColor) {
        accent.setFill()
        PlatformBezierPath(rect: rect).fill()
        accent.setStroke()
        let ring = PlatformBezierPath(ovalIn: CGRect(x: rect.minX - 4, y: rect.midY - 3, width: 6, height: 6))
        ring.lineWidth = 1.5
        ring.stroke()
    }

    /// A rounded box, outlined, or filled with the accent and checked.
    private static func drawCheckbox(_ rect: CGRect, checked: Bool, accent: PlatformColor) {
        let radius = (rect.width * 0.24).rounded()
        let box = PlatformBezierPath.rounded(rect.insetBy(dx: 0.75, dy: 0.75), radius: radius)
        guard checked else {
            PlatformColor.secondaryLabelColor.setStroke()
            box.lineWidth = 1.5
            box.stroke()
            return
        }
        accent.setFill()
        box.fill()
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.26, y: rect.minY + rect.height * 0.52))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.43, y: rect.minY + rect.height * 0.69))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.75, y: rect.minY + rect.height * 0.32))
        let check = PlatformBezierPath(cgPath: path)
        check.lineWidth = max(rect.width * 0.12, 1.5)
        check.lineCapStyle = .round
        check.lineJoinStyle = .round
        PlatformColor.white.setStroke()
        check.stroke()
    }
}
