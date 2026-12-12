import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Lists and quotes in the rendered view: nested bullets, task boxes, an ordered list numbered from its start whatever's
/// written, a list in a quote, a block's handle as the pointer rests on it, and the line where a dragged block would drop.
extension SnapshotTests {
    static let listDocument = """
    - Pack the tent
      - Stakes and lines
      - Ground sheet
    - [x] Book the campsite
    - [ ] Check the forecast

    3. Drive to the coast
    1. Set up camp
    1. Light the stove

    > Leave no trace:
    >
    > - Pack out the trash

    """

    @Test
    @MainActor
    func renderedLists() {
        assertBothAppearances(ListDocument(markdown: Self.listDocument, hoveredLeaf: 1, dropSlot: 6), size: CGSize(width: 620, height: 420))
    }

    @Test
    @MainActor
    func handleBesideAWrappedParagraph() {
        let paragraph = String(repeating: "Pitch the tent on high ground, away from the river and under no dead branches. ", count: 3)
        let markdown = "\(paragraph)\n\nCheck the forecast.\n\nPack the stove.\n"
        assertBothAppearances(ListDocument(markdown: markdown, hoveredLeaf: 0, dropSlot: 2), size: CGSize(width: 620, height: 260))
    }
}

/// A rendered document with the handle of leaf `hoveredLeaf` showing, as the pointer on it shows it, and the drop line a
/// drag of the first block would show before leaf `dropSlot`.
private struct ListDocument: NSViewRepresentable {
    let markdown: String
    let hoveredLeaf: Int
    let dropSlot: Int

    func makeNSView(context: Context) -> HoverHost {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        return HoverHost(list: list, hoveredLeaf: hoveredLeaf, dropSlot: dropSlot)
    }

    func updateNSView(_ view: HoverHost, context: Context) {}
}

/// Lays the list out, then puts the pointer on a block's handle and shows a drop line, which need the blocks placed.
private final class HoverHost: NSView {
    let list: BlockListView
    let hoveredLeaf: Int
    let dropSlot: Int

    init(list: BlockListView, hoveredLeaf: Int, dropSlot: Int) {
        self.list = list
        self.hoveredLeaf = hoveredLeaf
        self.dropSlot = dropSlot
        super.init(frame: .zero)
        addSubview(list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        list.frame = bounds
        list.tile()
        guard let view = list.engine.mounted[list.engine.index.firstItem(ofLeaf: hoveredLeaf)]?.view.textBlock,
              let document = list.engine.document else {
            return
        }
        list.engine.updateHandle(at: NSPoint(x: view.frame.midX, y: view.frame.midY))
        if let handle = list.canvas.handle {
            list.engine.updateHandle(at: NSPoint(x: handle.rect.midX, y: handle.rect.midY))
        }
        let below = list.engine.mounted[list.engine.index.firstItem(ofLeaf: dropSlot)]?.view.textBlock.frame ?? .zero
        let target = list.engine.dropTarget(for: document.moveUnit(at: 0), at: NSPoint(x: 0, y: below.minY - 2), startX: 0)
        list.canvas.dropIndicator = target?.indicator
    }
}
