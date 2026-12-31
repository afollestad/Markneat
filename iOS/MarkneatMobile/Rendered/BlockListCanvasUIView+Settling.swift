import MarkneatEditorCore
import MarkneatKit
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

    /// `settleInput()` before VoiceOver sets the selection to `range`, returned where the correction leaves it: UIKit
    /// accepts one itself only for the moves it makes.
    func settleInput(beforeVoiceOverSets range: UITextRange) -> UITextRange {
        guard voiceOver.isRunning(), let caret = (selectedTextRange?.end).map(Place.of) else {
            return range
        }
        settleInput()
        guard let settled = (selectedTextRange?.end).map(Place.of), settled.index == caret.index, settled != caret else {
            return range
        }
        let places = [range.start, range.end].map(Place.of).map { place in
            guard place.index == caret.index, place.offset >= caret.offset else {
                return place
            }
            return DocumentPosition(index: place.index, offset: place.offset + settled.offset - caret.offset)
        }
        return PlaceRange(places[0], places[1], upstream: Place.isUpstream(range.end))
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
