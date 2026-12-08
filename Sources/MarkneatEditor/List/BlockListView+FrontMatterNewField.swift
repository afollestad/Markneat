import AppKit
import MarkneatKit

/// The header's Add Field row: a name and a value, written as one step once the row is left (`commitLeft` for a press).
extension BlockListView {
    /// Takes the new field's row away, nothing written, as Esc does.
    func discardNewFrontMatterField() {
        guard let header = frontMatterHeader, header.addsField else {
            return
        }
        let hadKeyboard = hasKeyboard(.newField, in: header)
        if hadKeyboard, let field = header.host.editingField {
            abortEditing(field)
        }
        if hadKeyboard {
            leaveFrontMatterHeader()
        }
        removeAddingInput(.newField)
    }

    /// The new field's row: its name goes on to its value, the field written only as the row's left.
    func newFieldEnded(_ input: FrontMatterInput, text: String, end: FrontMatterInputEnd) {
        switch (input, end) {
        case (_, .escaped):
            closeAdding(.newField, leaving: end)
        case (.newField, .returned) where text.trimmingCharacters(in: .whitespaces).isEmpty && newFieldText(.newFieldValue).isEmpty:
            closeAdding(.newField, leaving: end)
        case (.newField, .returned), (.newField, .tabbed):
            focus(.newFieldValue)
        case (.newFieldValue, .backtabbed):
            focus(.newField)
        default:
            addNewField(leaving: input, end)
        }
    }

    /// Adds the field the new field's row holds as a key leaves the row, the keyboard going on before the row goes: an
    /// input removed while it has it would drop it to the window.
    private func addNewField(leaving input: FrontMatterInput, _ end: FrontMatterInputEnd) {
        let name = newFieldText(.newField).trimmingCharacters(in: .whitespaces)
        let value = newFieldText(.newFieldValue)
        if name.isEmpty, value.isEmpty {
            closeAdding(.newField, leaving: end)
            return
        }
        // Read before the commit: Shift-Tab from the name would land on the row it adds.
        let next = self.input(after: input, end)
        guard !name.isEmpty, commitFrontMatter(.addField(name: name, value: value), named: "Add Field") else {
            NSSound.beep()
            focus(.newField)
            return
        }
        focus(next)
        removeAddingInput(.newField)
    }

    /// What the new field's `input` holds: read from the field, which no redraw sets (`FrontMatterTextField`).
    func newFieldText(_ input: FrontMatterInput) -> String {
        Self.entered(frontMatterHeader?.host.field(for: input)?.stringValue ?? "", in: input)
    }
}
