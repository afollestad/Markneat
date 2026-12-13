import AppKit
import MarkneatEditorCore
import MarkneatKit

/// AppKit's typing into a block, through the rules every platform's block shares (`TypingBlock.swift`).
extension TextBlockView {
    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        guard let replacementString else {
            return false
        }
        return prepareEdit(of: affectedCharRange, with: replacementString) {
            super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        }
    }

    /// AppKit asks this too for some edits (Make Upper Case, after `shouldChangeText(in:replacementString:)`), and makes
    /// the edit on its answer: across a table row's cells, the cells stay, spliced once (`spliceCells`).
    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ranges = affectedRanges.map(\.rangeValue)
        guard tableLook != nil else {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }
        // A change of attributes alone is refused, as `shouldChangeText(in:replacementString:)` refuses it.
        guard let replacementStrings else {
            return false
        }
        let replacement = replacementStrings.first ?? ""
        // Asked again about the edit just spliced, whose range may no longer hold the break it moved (`STRASSE`).
        if ranges.count == 1, let spliced = typing.splicedEdit, spliced == (ranges[0], replacement) {
            typing.splicedEdit = nil
            return false
        }
        typing.splicedEdit = nil
        guard !hasMarkedText(), ranges.contains(where: crossesCells) else {
            return super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        }
        if ranges.count == 1 {
            _ = spliceCells(ranges[0], with: replacement)
        }
        return false
    }

    /// The rules typed text closes run once it's in the text as typed (`TypingBlock.typed(_:wasComposing:)`).
    override func insertText(_ string: Any, replacementRange: NSRange) {
        guard let list else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        list.reportingSelectionChange(.edit) {
            insertTyped(string, replacementRange: replacementRange)
        }
    }

    private func insertTyped(_ string: Any, replacementRange: NSRange) {
        let wasComposing = hasMarkedText()
        // Keypad Enter with modifiers no key binding names (⇧) arrives as its character, U+0003, which would go into the
        // file unseen: it's Return, ⇧ and all.
        if !wasComposing, (string as? String) == "\u{3}" {
            doCommand(by: #selector(insertNewline(_:)))
            return
        }
        super.insertText(string, replacementRange: replacementRange)
        typed((string as? String) ?? (string as? NSAttributedString)?.string, wasComposing: wasComposing)
    }

    override func didChangeText() {
        settleEdit {
            super.didChangeText()
        }
    }
}
