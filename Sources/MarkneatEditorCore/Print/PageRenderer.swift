/// Draws a page of a list laid out for print (`BlockListEngine.isPrintLayout`), with its blocks mounted, into the current
/// graphics context of a flipped view in the canvas's coordinates, clipped to the page: the chrome beside the blocks,
/// then each block as its view shows it.
package enum PageRenderer {
    /// Draws what of the list `page` (its stretch of the canvas) shows; `chrome` is what the host was last given.
    package static func draw(_ engine: BlockListEngine, chrome: [BlockChrome], page: CGRect) {
        savingGraphicsState {
            PlatformBezierPath(rect: page).addClip()
            drawClipped(engine, chrome: chrome, page: page)
        }
    }

    private static func drawClipped(_ engine: BlockListEngine, chrome: [BlockChrome], page: CGRect) {
        CanvasPainter.draw(chrome, in: page, markerFont: engine.theme.bodyFont, accent: engine.theme.accent)
        for (_, block) in engine.mounted.sorted(by: { $0.key < $1.key }) {
            let view = block.view
            guard let rendered = view.rendered, rendered.appearance != .frontMatterHeader, view.frameInList.intersects(page),
                  let layoutManager = view.blockLayoutManager, let container = view.blockTextContainer else {
                continue
            }
            let bounds = view.canvasRect(fromView: CGRect(origin: .zero, size: view.frame.size))
            BlockPainter.drawBackground(of: rendered, table: view.tableLook, in: bounds)
            let origin = CGPoint(x: bounds.minX + view.textOrigin.x, y: bounds.minY + view.textOrigin.y)
            for run in runs(in: layoutManager, container: container, onto: page.offsetBy(dx: -origin.x, dy: -origin.y)) {
                layoutManager.drawBackground(forGlyphRange: run, at: origin)
                layoutManager.drawGlyphs(forGlyphRange: run, at: origin)
            }
            BlockPainter.drawForeground(of: rendered, table: view.tableLook, isLastTableRow: view.isLastTableRow, in: bounds)
        }
    }

    /// The runs of glyphs, in glyph order, on lines reaching more than half a point onto `page` (in the container's
    /// coordinates): a line drawn out of sight past the page's edge would be in that page's PDF text as well as its own
    /// page's. A table row's glyphs run cell after cell, so lines of one cell on the page can have lines of another
    /// between them in glyph order that aren't.
    private static func runs(in layoutManager: NSLayoutManager, container: NSTextContainer, onto page: CGRect) -> [NSRange] {
        var runs: [NSRange] = []
        let glyphs = layoutManager.glyphRange(for: container)
        layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, lineGlyphs, _ in
            guard min(rect.maxY, page.maxY) - max(rect.minY, page.minY) > 0.5 else {
                return
            }
            if let last = runs.last, NSMaxRange(last) == lineGlyphs.location {
                runs[runs.count - 1] = NSUnionRange(last, lineGlyphs)
            } else {
                runs.append(lineGlyphs)
            }
        }
        return runs
    }
}
