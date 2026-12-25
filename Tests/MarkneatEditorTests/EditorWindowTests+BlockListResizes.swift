import AppKit
@_spi(Benchmarks) import MarkneatEditorCore
import MarkneatKit
import Testing

@_spi(Benchmarks) @testable import MarkneatEditor

/// The rendered view keeping its place as its text rewraps.
extension EditorWindowTests {
    /// A narrower window rewraps every block, while the block at the top stays there.
    @Test
    func blockListKeepsItsPlaceThroughAResize() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.4)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))

        window.setContentSize(NSSize(width: 360, height: 400))
        window.layoutIfNeeded()
        list.tile()
        let moved = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(moved.item == anchor.item)
        #expect(abs(moved.offset - anchor.offset) < 0.5)
        #expect(list.engine.mounted.values.allSatisfy { $0.width <= list.engine.columnGeometry().width })
        Self.expectTiled(list)
    }

    /// A larger text size rescales and re-measures, with the same block at the top.
    @Test
    func blockListKeepsItsPlaceThroughATextSizeChange() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.canvas.frame.height * 0.5)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))

        list.setTheme(EditorTheme(textSize: 20, accent: Self.accent))
        let moved = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(moved.item == anchor.item)
        Self.expectTiled(list)
        let font = list.engine.mounted.values.first?.view.textBlock.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        #expect((font?.pointSize ?? 0) >= 17)
    }

    /// A sliver of a block left at the view's top, under half a point, is gone from view: through a resize that rewraps it
    /// taller, the block below stays at the top.
    @Test
    func aSliverAtTheTopDoesntHoldThePlace() throws {
        let (window, list) = Self.hostList()
        defer { window.close() }
        let document = try #require(list.engine.document)
        let leaf = try #require((0..<document.leaves.count).first { leaf in
            PlainTextProjection.text(of: document.content(at: leaf)).hasPrefix("Paragraph 8:")
        })
        let item = list.engine.index.firstItem(ofLeaf: leaf)
        list.engine.scroll(toLeaf: leaf)
        let geometry = list.engine.columnGeometry()
        Self.scroll(list, to: geometry.top + CGFloat(list.engine.index.y(ofItem: item + 1)) - 0.2)
        let anchor = try #require(list.engine.captureAnchor(list.engine.columnGeometry()))
        #expect(anchor.item == item + 1)
        let height = list.engine.index.height(ofItem: item)
        window.setContentSize(NSSize(width: 360, height: 400))
        window.layoutIfNeeded()
        list.tile()
        #expect(list.engine.index.height(ofItem: item) > height)
        let shown = Double(list.engine.visibleTop - list.engine.columnGeometry().top) - list.engine.index.y(ofItem: item + 1)
        #expect(abs(shown + 0.2) < 0.5)
    }

    /// AppKit's nudge of the scroll to the pixel grid doesn't bring a sliver of a block back past half a point.
    @Test
    func aResizesNudgeDoesntBringASliverBack() throws {
        // AppKit nudges only a window that has been shown.
        let (window, list) = Self.hostList(shown: true)
        defer { window.close() }
        let document = try #require(list.engine.document)
        let leaves = (0..<document.leaves.count).filter { leaf in
            PlainTextProjection.text(of: document.content(at: leaf)).hasPrefix("Paragraph ")
        }
        var worst = 0.0
        for leaf in leaves.prefix(12) {
            let item = list.engine.index.firstItem(ofLeaf: leaf)
            list.engine.scroll(toLeaf: leaf)
            for sliver in [0.3, 0.4, 0.49] {
                let below = list.engine.columnGeometry().top + CGFloat(list.engine.index.y(ofItem: item + 1))
                Self.scroll(list, to: below - sliver)
                window.setContentSize(NSSize(width: 360, height: 400))
                window.layoutIfNeeded()
                let top = Double(list.engine.visibleTop - list.engine.columnGeometry().top)
                worst = max(worst, abs(top - (list.engine.index.y(ofItem: item + 1) - sliver)))
                window.setContentSize(NSSize(width: 520, height: 400))
                window.layoutIfNeeded()
            }
        }
        #expect(worst < 0.01)
    }

    /// AppKit's nudge doesn't take the view off the document's end, leaving the last lines below as they rewrap. Each
    /// width puts the end elsewhere on the pixel grid: one that lands on it gets no nudge.
    @Test(arguments: [520.0, 514, 505, 496, 487], [400.0, 500])
    func aResizesNudgeDoesntLeaveTheEnd(width: CGFloat, newHeight: CGFloat) {
        let (window, list) = Self.hostList(width: width, shown: true)
        defer { window.close() }
        Self.scroll(list, to: list.engine.scrollLimits.upper)
        let limit = list.engine.scrollLimits.upper
        window.setContentSize(NSSize(width: 360, height: newHeight))
        window.layoutIfNeeded()
        #expect(list.engine.scrollLimits.upper > limit)
        #expect(abs(list.contentView.bounds.minY - list.engine.scrollLimits.upper) < 0.5)
    }

    /// A window made shorter at the document's end stays there, step by step as it's dragged, whatever its width does.
    @Test(arguments: [0.0, -4, 4], [false, true])
    func aShorterViewStaysAtTheEnd(widthStep: CGFloat, shown: Bool) {
        let (window, list) = Self.hostList(shown: shown)
        defer { window.close() }
        Self.scroll(list, to: list.engine.scrollLimits.upper)
        var worst: CGFloat = 0
        for step in 1...20 {
            window.setContentSize(NSSize(width: 520 + widthStep * CGFloat(step), height: 400 - 7 * CGFloat(step)))
            window.layoutIfNeeded()
            worst = max(worst, abs(list.contentView.bounds.minY - list.engine.scrollLimits.upper))
        }
        #expect(worst < 0.5)
    }

    /// Away from the end, what's at the top stays there as the window gets shorter.
    @Test
    func aShorterViewAboveTheEndKeepsItsTop() {
        let (window, list) = Self.hostList()
        defer { window.close() }
        Self.scroll(list, to: list.engine.scrollLimits.upper)
        let top = list.engine.scrollLimits.upper - 2
        Self.scroll(list, to: top)
        window.setContentSize(NSSize(width: 520, height: 300))
        window.layoutIfNeeded()
        #expect(abs(list.contentView.bounds.minY - top) < 0.01)
    }

    /// A note that fits stays at its top as the window gets too short for it, though it's at its end too as it stops
    /// fitting.
    @Test(arguments: [0.1, 0.3, 0.5])
    func aViewItsDocumentOutgrowsStaysAtTheTop(over: CGFloat) {
        let (window, list) = Self.hostList()
        defer { window.close() }
        list.setDocument(MarkdownParser.parse(SourceBuffer("# Title\n\nOne\n\nTwo\n\nThree\n\nFour\n")), keepingPlace: false)
        func resize(to height: CGFloat) {
            list.setFrameSize(NSSize(width: 520, height: height))
            list.tile()
        }
        // Too short for it, the canvas is as tall as the document.
        resize(to: 40)
        let height = list.canvas.frame.height
        for shorter in [-1, over, 1 + over, 20 + over, 60 + over] {
            resize(to: height - shorter)
        }
        #expect(list.engine.scrollLimits.upper > 50)
        #expect(list.contentView.bounds.minY <= 0.5)
    }
}
