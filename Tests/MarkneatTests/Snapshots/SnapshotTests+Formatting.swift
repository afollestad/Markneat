import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The rendered view's formatting surfaces: a link's card, and the slash menu narrowed to nothing yet.
extension SnapshotTests {
    @Test
    @MainActor
    func renderedLinkCard() {
        let card = LinkCard(
            text: "the docs",
            destination: "https://markneat.af.codes/docs",
            editsText: true,
            exists: true,
            removable: true,
            allowsWritingTools: true,
            onApply: { _, _ in },
            onRemove: {},
            onOpen: {},
            onCancel: {},
            onFocus: {}
        )
        assertBothAppearances(card.padding(24), size: CGSize(width: 400, height: 170))
    }

    @Test
    @MainActor
    func renderedSlashMenu() {
        let model = SlashMenuModel()
        model.rows = SlashItem.all.enumerated().map { SlashMenuModel.Row(id: $0.offset, title: $0.element.title, symbol: $0.element.symbol) }
        model.selected = 1
        let menu = SlashMenu(model: model, accent: Color(nsColor: SnapshotAccent.color))
        assertBothAppearances(menu.padding(24), size: CGSize(width: 290, height: 310))
    }
}
