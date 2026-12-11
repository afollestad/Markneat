import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Heights through a change of line spacing, fonts, text size, or column width: blocks off screen, measured or only
/// estimated, follow the new look at once (`TextScales`), and, as each lays text out anew, are measured again around the
/// view.
extension EditorWindowTests {
    /// Paragraphs of varied lengths, one-line list items, headings (a few running onto a second line), and code, whose
    /// lines a body line spacing change leaves alone.
    private static let themedDocument: MarkdownDocument = {
        var parts: [String] = []
        for section in 0..<40 {
            parts.append("## Section \(section)")
            if section.isMultiple(of: 10) {
                parts.append("### A heading long enough to run on across the whole column and onto a second line \(section)")
            }
            let words = String(repeating: "several plain words to wrap across lines ", count: 1 + section % 7)
            parts.append("Paragraph \(section): \(words)and an end.")
            parts.append("- one\n- two\n- three \(section)")
            if section % 3 == 0 {
                parts.append("```\n" + (0..<(2 + section % 5)).map { "let line\($0) = \($0)" }.joined(separator: "\n") + "\n```")
            }
        }
        return MarkdownParser.parse(SourceBuffer(parts.joined(separator: "\n\n") + "\n"))
    }()

    private static func hostThemed(_ theme: EditorTheme) -> (NSWindow, BlockListView) {
        let list = BlockListView(theme: theme)
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 520, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = list
        // The width the column gets mustn't hang on whether this Mac shows scroll bars always.
        list.scrollerStyle = .overlay
        list.setDocument(themedDocument)
        window.layoutIfNeeded()
        list.tile()
        return (window, list)
    }

    /// An item's height in the index against its height laid out in the list's theme now, block alone.
    private struct Height {
        let item: Int
        let indexed: Double
        let laidOut: Double
    }

    /// Each unmounted item's `Height`.
    private static func offScreenHeights(_ list: BlockListView) throws -> [Height] {
        let document = try #require(list.engine.document)
        let geometry = list.engine.columnGeometry()
        return (0..<list.engine.index.count).filter { list.engine.mounted[$0] == nil }.map { item in
            let request = list.engine.prefetchRequest(for: item, document, geometry)
            let block = request.render(in: document, theme: list.theme, images: list.engine.imageContext)
            let laidOut = Double(BlockMeasurer.measure(block, width: request.width).height)
            return Height(item: item, indexed: list.engine.index.height(ofItem: item) - list.engine.index.gap(ofItem: item), laidOut: laidOut)
        }
    }

    /// Scrolls through the whole document, so every block is measured, and back to the top.
    private static func measureEverything(_ list: BlockListView) {
        var position: CGFloat = 0
        while position < list.canvas.frame.height {
            list.contentView.scroll(to: NSPoint(x: 0, y: position))
            list.reflectScrolledClipView(list.contentView)
            position += 300
        }
        list.contentView.scroll(to: .zero)
        list.reflectScrolledClipView(list.contentView)
    }

    /// Blocks measured before a change of line spacing, and off screen as it happens, take the heights they'd measure
    /// now, rather than keeping the old ones (8% short at Loose here, 3% tall at Tight). Spacing moves no line break, so
    /// this holds at any width.
    @Test(arguments: SpacingChange.allCases)
    func blocksOffScreenFollowALineSpacingChange(_ change: SpacingChange) throws {
        let (window, list) = Self.hostThemed(EditorTheme(textSize: 14, accent: Self.accent))
        defer { window.close() }
        Self.measureEverything(list)
        #expect((0..<list.engine.index.count).allSatisfy(list.engine.index.isMeasured))

        list.setTheme(EditorTheme(textSize: 14, accent: Self.accent, lineSpacing: change.lineSpacing))
        let heights = try Self.offScreenHeights(list)
        #expect(heights.count > 50)
        let total = heights.reduce(0) { $0 + $1.indexed } / heights.reduce(0) { $0 + $1.laidOut }
        #expect(abs(total - 1) < 0.005, "the whole document's height")
        let worst = heights.max { abs($0.indexed - $0.laidOut) < abs($1.indexed - $1.laidOut) }
        #expect(worst.map { abs($0.indexed - $0.laidOut) <= 1.5 } == true, "item \(worst?.item ?? -1)")
    }

    /// Blocks that don't wrap (one-line level-2 headings and code), measured before a change of fonts and off screen
    /// as it happens, take their lines' new heights: Zapfino's run about three times the system font's. (Wrapping text
    /// can only be guessed at: a wider font moves its line breaks.)
    @Test
    func blocksOffScreenThatDontWrapFollowAFontChange() throws {
        let (window, list) = Self.hostThemed(EditorTheme(textSize: 14, accent: Self.accent))
        defer { window.close() }
        Self.measureEverything(list)
        let document = try #require(list.engine.document)

        list.setTheme(EditorTheme(textSize: 14, accent: Self.accent, headingFont: .family("Zapfino"), codeFont: .family("Courier New")))
        let unwrapped = try Self.offScreenHeights(list).filter { height in
            switch document.leaves[list.engine.index.leaf(ofItem: height.item)].kind {
            case .heading(level: 2, _), .code: true
            default: false
            }
        }
        #expect(unwrapped.count > 20)
        // Within a line's rounding, and a code panel's padding, which scales with its lines.
        let worst = unwrapped.max { abs($0.indexed / $0.laidOut - 1) < abs($1.indexed / $1.laidOut - 1) }
        #expect(worst.map { abs($0.indexed / $0.laidOut - 1) < 0.025 } == true, "item \(worst?.item ?? -1)")
    }

    /// Wrapping text through a change of body font, text size, or column width can only be estimated (the line breaks
    /// move), but the document, measured in the old look, stands near its new height: with the new characters' width (a
    /// 5% bound against Courier New's 8% without it), at the new size against the default look's at that size, and at
    /// the new width; through a line spacing change, which moves no line break, nearly exactly. The bounds are tuned to
    /// this window's width: a few points either way, line breaks step the totals by several percent.
    @Test(arguments: [
        BodyChange.font("Courier New"), .size(16), .size(20), .size(11), .spacing(0.5), .column(400)
    ])
    func theDocumentFollowsAChangeOfLook(_ change: BodyChange) throws {
        let (window, list) = Self.hostThemed(EditorTheme(textSize: 14, accent: Self.accent))
        defer { window.close() }
        Self.measureEverything(list)

        list.setTheme(change.theme(accent: Self.accent))
        let heights = try Self.offScreenHeights(list)
        #expect(heights.count > 50)
        let total = heights.reduce(0) { $0 + $1.indexed } / heights.reduce(0) { $0 + $1.laidOut }
        #expect(abs(total - 1) < change.bound, "the whole document's height")
    }

    /// Estimates for a document opened in a look other than the default's follow that look: a document opened at Loose
    /// stands as much taller than at Normal, estimated, as it is measured.
    @Test
    func estimatesFollowTheLineSpacing() throws {
        func heights(_ theme: EditorTheme) throws -> (estimated: Double, laidOut: Double) {
            let (window, list) = Self.hostThemed(theme)
            defer { window.close() }
            let unmeasured = try Self.offScreenHeights(list).filter { !list.engine.index.isMeasured($0.item) }
            return (unmeasured.reduce(0) { $0 + $1.indexed }, unmeasured.reduce(0) { $0 + $1.laidOut })
        }
        let normal = try heights(EditorTheme(textSize: 14, accent: Self.accent))
        let loose = try heights(EditorTheme(textSize: 14, accent: Self.accent, lineSpacing: 0.75))
        #expect(abs((loose.estimated / normal.estimated) / (loose.laidOut / normal.laidOut) - 1) < 0.03)
    }

    /// What was measured in the old look is measured again around the view: an estimate meanwhile, never taken for
    /// exact. A text size or column width change too, though every height is in em: a block's line breaks move (one
    /// came out a line off, 19 pt indexed against 41). An accent alone lays nothing out anew.
    @Test(arguments: [BodyChange.size(16), .spacing(0.5), .column(400)])
    func aChangeOfLookMeasuresAgainAroundTheView(_ change: BodyChange) async throws {
        let (window, list) = Self.hostThemed(EditorTheme(textSize: 14, accent: Self.accent))
        defer { window.close() }
        Self.measureEverything(list)
        list.setTheme(EditorTheme(textSize: 14, accent: .systemTeal))
        #expect((0..<list.engine.index.count).allSatisfy(list.engine.index.isMeasured))

        list.setTheme(change.theme(accent: Self.accent))
        let offScreen = (0..<list.engine.index.count).filter { list.engine.mounted[$0] == nil }
        #expect(offScreen.allSatisfy { !list.engine.index.isMeasured($0) })
        #expect(list.engine.mounted.keys.allSatisfy(list.engine.index.isMeasured))
        let next = try #require(list.engine.mounted.keys.max()) + 1
        await list.engine.prefetch?.value
        #expect(list.engine.index.isMeasured(next))
    }

    /// Code measured at one width and off screen through a resize keeps its height: its lines don't wrap, so nothing of
    /// it rescales with the column (a code block was indexed up to two-thirds taller at 300 wide).
    @Test(arguments: [300.0, 900.0])
    func codeOffScreenKeepsItsHeightThroughAResize(_ width: Double) throws {
        let (window, list) = Self.hostThemed(EditorTheme(textSize: 14, accent: Self.accent))
        defer { window.close() }
        Self.measureEverything(list)
        let document = try #require(list.engine.document)

        window.setContentSize(NSSize(width: width, height: 400))
        window.layoutIfNeeded()
        list.tile()
        let code = try Self.offScreenHeights(list).filter { height in
            if case .code = document.leaves[list.engine.index.leaf(ofItem: height.item)].kind { true } else { false }
        }
        #expect(code.count > 5)
        let worst = code.max { abs($0.indexed - $0.laidOut) < abs($1.indexed - $1.laidOut) }
        #expect(worst.map { abs($0.indexed - $0.laidOut) < 0.5 } == true, "item \(worst?.item ?? -1)")
    }
}

/// A change of line spacing, from Normal.
enum SpacingChange: CaseIterable {
    case loose, tight

    var lineSpacing: CGFloat {
        switch self {
        case .loose: 0.75
        case .tight: 0.15
        }
    }
}

/// A change of body font, text size, line spacing, or column width, from the default look at 14 points.
enum BodyChange: Sendable, CustomTestStringConvertible {
    case font(String)
    case size(CGFloat)
    case spacing(CGFloat)
    case column(CGFloat)

    func theme(accent: NSColor) -> EditorTheme {
        switch self {
        case .font(let family): EditorTheme(textSize: 14, accent: accent, bodyFont: .family(family))
        case .size(let size): EditorTheme(textSize: size, accent: accent)
        case .spacing(let spacing): EditorTheme(textSize: 14, accent: accent, lineSpacing: spacing)
        case .column(let width): EditorTheme(textSize: 14, accent: accent, columnWidth: width)
        }
    }

    /// How far the document's estimate may stray: wrapping moves with a font, a size or a width, never with spacing.
    var bound: Double {
        switch self {
        case .font: 0.05
        case .size, .column: 0.06
        case .spacing: 0.005
        }
    }

    var testDescription: String {
        switch self {
        case .font(let family): family
        case .size(let size): "\(Int(size)) pt"
        case .spacing(let spacing): "spacing \(spacing)"
        case .column(let width): "column \(Int(width)) pt"
        }
    }
}
