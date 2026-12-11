import AppKit

extension TextBlockView {
    /// Runs `draw`, the view's drawing, with TextKit drawing only the lines on the page being printed, in print layout
    /// (`BlockLayoutManager.printedPage`).
    func drawingOnlyThePrintedPage(_ draw: () -> Void) {
        guard let list, list.engine.isPrintLayout, let canvas = list.documentView,
              let layoutManager = layoutManager as? BlockLayoutManager else {
            draw()
            return
        }
        let origin = textContainerOrigin
        layoutManager.printedPage = convert(list.documentVisibleRect, from: canvas).offsetBy(dx: -origin.x, dy: -origin.y)
        defer { layoutManager.printedPage = nil }
        draw()
    }
}
