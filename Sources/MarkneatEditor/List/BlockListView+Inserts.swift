import AppKit
import MarkneatEditorCore
import MarkneatKit

extension BlockListView {
    /// Insert ▸: a link is edited in its card, images are chosen in a panel, and a footnote goes in
    /// with its note; the engine makes the rest (`BlockListEngine.insertBlock(_:)`).
    func insertBlock(_ command: InsertCommand) {
        switch command {
        case .link:
            engine.editLink()
        case .image:
            chooseImagesToInsert()
        case .footnote:
            insertFootnote()
        default:
            engine.insertBlock(command)
        }
    }

    func canInsertBlock(_ command: InsertCommand) -> Bool {
        switch command {
        case .link, .footnote:
            // A marker goes where a link's text can.
            engine.linkableLeaf() != nil
        case .image:
            canInsertImages
        default:
            engine.canInsertBlock(command)
        }
    }
}
