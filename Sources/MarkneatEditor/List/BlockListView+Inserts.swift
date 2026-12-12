import AppKit
import MarkneatEditorCore
import MarkneatKit

extension BlockListView {
    /// Insert ▸: a footnote goes in with its note; the engine makes the rest (`BlockListEngine.insertBlock(_:)`).
    func insertBlock(_ command: InsertCommand) {
        if command == .footnote {
            insertFootnote()
        } else {
            engine.insertBlock(command)
        }
    }

    func canInsertBlock(_ command: InsertCommand) -> Bool {
        // A marker goes where a link's text can.
        command == .footnote ? engine.linkableLeaf() != nil : engine.canInsertBlock(command)
    }
}
