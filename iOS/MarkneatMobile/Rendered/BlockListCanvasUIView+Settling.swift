import MarkneatEditorCore
import UIKit

extension BlockListCanvasUIView {
    /// Lands the autocorrection the input system accepts as the selection moves, before a command moves it: accepted
    /// during the move, its edit lands where the selection no longer is, undoing the move or dropping its selection.
    func settleInput() {
        // None is pending while composing, where the will/did pair would reach the input method mid-composition.
        guard let block = editedBlock, !block.hasMarkedText(), changedUnderInput == nil, !block.isCaretClearOfWords else {
            return
        }
        inputDelegate?.selectionWillChange(self)
        inputDelegate?.selectionDidChange(self)
    }
}

extension TextBlockUIView {
    /// Whether the caret starts the text or follows a space, where no autocorrection can be pending: the will/did pair would
    /// only lift the software keyboard's Shift, so Bold tapped after it would type a small letter.
    fileprivate var isCaretClearOfWords: Bool {
        guard textSelection.length == 0, textSelection.location > 0 else {
            return textSelection.length == 0
        }
        let before = (storage.string as NSString).character(at: textSelection.location - 1)
        return Unicode.Scalar(before).map(CharacterSet.whitespacesAndNewlines.contains) == true
    }
}
