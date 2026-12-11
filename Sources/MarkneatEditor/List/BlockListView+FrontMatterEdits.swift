import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Editing front matter in its header (`FrontMatter/`): a value commits as its input's editing ends, each change one
/// undo step in the document's history, while typing in an input undoes in `fieldsUndoManager`.
extension BlockListView {
    package var frontMatterHeaderHasKeyboard: Bool {
        guard let host = frontMatterHeader?.host, let responder = window?.firstResponder as? NSView else {
            return false
        }
        return responder.isDescendant(of: host)
    }

    /// Whether the document's text has the keyboard: the canvas or a block, not the header's inputs, which sit on the
    /// canvas too.
    var documentHasKeyboard: Bool {
        guard let responder = window?.firstResponder as? NSView, responder.isDescendant(of: canvas) else {
            return false
        }
        return !frontMatterHeaderHasKeyboard
    }

    /// Applies `edit` to the front matter the header shows as one undo step. Refused (false) when the file can't be
    /// edited, the edit changes nothing, or the front matter changed since the header showed it, where its rows' IDs
    /// may name other fields.
    @discardableResult
    func commitFrontMatter(_ edit: FrontMatterEdit, named name: String) -> Bool {
        commitMarkedText()
        // No fields shown while the header waits for its first: the edit makes the front matter.
        guard isEditable, let document = engine.document, let header = frontMatterHeader, document.frontMatterFields() == header.fields else {
            return false
        }
        if document.leaves.first?.kind != .frontMatter {
            // Makes the front matter, a leaf added: tried on a copy first, as one refused records no step.
            var tried = document
            guard tried.editFrontMatter(edit) else {
                return false
            }
            return engine.commitStructural(touching: 0, named: name, diffing: true) {
                $0.editFrontMatter(edit)
            }
        }
        // Set by the change, and read once it's made (`changing` is an autoclosure): an edit that changes nothing records
        // no step.
        var changed: [Int]?
        return engine.commitStructural(touching: 0, named: name, changing: changed ?? []) {
            changed = $0.editFrontMatter(edit) ? [0] : []
        }
    }

    /// Commits what's typed in a field's value, the input keeping the keyboard: a save, a file switch or quitting reads
    /// the document with the input still editing.
    func commitFrontMatterValue() {
        guard let field = frontMatterHeader?.host.editingField, case .value(let id)? = field.input, let editor = field.currentEditor(),
              let row = frontMatterHeader?.host.content.rows.first(where: { $0.id == id }) else {
            return
        }
        let text = Self.entered(editor.string, in: .value(id), holding: row.value)
        if text != row.value {
            commitFrontMatter(.setValue(id, value: text), named: "Change Field")
        }
        // Committed, or refused where it never can be.
        setFrontMatterValueHeld(false)
    }

    /// Whether a field's value input holds text the document doesn't: the app counts it as uncommitted, as it does a
    /// composition (`EditorController.isComposing`), so a change on disk makes a conflict rather than a reload that
    /// would drop it. The new tag's and field's inputs don't count: they hold nothing of the document yet.
    var frontMatterHoldsValue: Bool {
        frontMatterHeader?.holdsValue ?? false
    }

    func frontMatterInputChanged(_ input: FrontMatterInput, text: String) {
        if input == .newTag, let header = frontMatterHeader {
            // The pill grows with the tag, the header shown afresh only as its width changes.
            let width = { FrontMatterHeader.newTagWidth(for: $0, theme: self.theme) }
            let before = width(header.newTag)
            header.newTag = Self.entered(text, in: input)
            if width(header.newTag) != before {
                refreshFrontMatterHeader()
            }
            return
        }
        fitFrontMatterInputSoon()
        guard case .value(let id) = input, let row = frontMatterHeader?.host.content.rows.first(where: { $0.id == id }) else {
            return
        }
        setFrontMatterValueHeld(Self.entered(text, in: input, holding: row.value) != row.value)
    }

    /// Ends the header's editing as it hides or shows other front matter: what's typed in an input commits, unless
    /// `discarding`, and the canvas takes the keyboard it had; the new tag's and new field's inputs go.
    package func finishFrontMatterEditing(discarding: Bool) {
        guard let header = frontMatterHeader else {
            return
        }
        if frontMatterHeaderHasKeyboard {
            if discarding, let field = header.host.editingField {
                abortEditing(field)
            }
            window?.makeFirstResponder(canvas)
        }
        // Now, not on the later turn its end put the commit off to (`commitLeft`), which would find the input closed:
        // the keyboard may have left it already, as its view left the window.
        if !discarding {
            for input in [FrontMatterInput.newTag, .newField] {
                commitLeft(input)
            }
        }
        setFrontMatterValueHeld(false)
        header.returnTo = nil
        if header.addsTag || header.addsField {
            header.addsTag = false
            header.addsField = false
            header.shown = nil
            engine.mounted[0]?.generation = -1
        }
    }

    /// A block that takes no keyboard (a divider, a rendered block) passes its press to the list with a header input
    /// still editing: it ends first, its commit landing once the press ends (`commitLeft`).
    func endFrontMatterInputForPress() {
        if frontMatterHeaderHasKeyboard {
            window?.makeFirstResponder(canvas)
        }
    }

    func beginAddingFrontMatterTag() {
        beginAdding(.newTag)
    }

    func beginAddingFrontMatterField() {
        beginAdding(.newField)
    }

    func frontMatterInputTookKeyboard() {
        closeLinkCard()
        closeSlashMenu()
        engine.concealSource(unlessShowing: nil)
        engine.selection = nil
        engine.blockSelection = nil
        // Holding what the header was measured with: nothing's typed yet.
        let field = frontMatterHeader?.host.editingField
        frontMatterHeader?.inputFit = field.flatMap { field in
            field.input.map { ($0, field.wrappedSize) }
        }
        fitFrontMatterInputSoon()
    }

    func frontMatterInputEnded(_ input: FrontMatterInput, text: String, end: FrontMatterInputEnd) {
        guard let header = frontMatterHeader else {
            return
        }
        switch input {
        case .value(let id):
            defer {
                setFrontMatterValueHeld(false)
            }
            guard let row = header.host.content.rows.first(where: { $0.id == id }) else {
                return
            }
            if end == .escaped {
                if let field = header.host.editingField {
                    abortEditing(field)
                }
                leaveFrontMatterHeader()
                return
            }
            let value = Self.entered(text, in: input, holding: row.value)
            guard value == row.value || commitFrontMatter(.setValue(id, value: value), named: "Change Field") else {
                NSSound.beep()
                return
            }
            move(from: input, end)
            if text != value {
                afterPressEnds { [weak self] in
                    self?.showFrontMatterValue(id)
                }
            }
        case .newTag where end == .left, .newField where end == .left, .newFieldValue where end == .left:
            afterPressEnds { [weak self] in
                self?.commitLeft(input == .newTag ? .newTag : .newField)
            }
        case .newTag:
            guard commitNewTag(Self.entered(text, in: input).trimmingCharacters(in: .whitespaces), end: end) else {
                return
            }
            if end == .returned {
                // Another tag can follow straight away.
                header.host.field(for: .newTag)?.stringValue = ""
            } else {
                closeAdding(.newTag, leaving: end)
            }
        case .newField, .newFieldValue:
            newFieldEnded(input, text: Self.entered(text, in: input), end: end)
        }
    }

    /// Commits what the new tag's input or field's row holds once the keyboard left it, its input going first, so the
    /// header changes height once: read now, as it may have been left more than once.
    private func commitLeft(_ input: FrontMatterInput) {
        // One that took the keyboard back meanwhile stays, and commits as it ends again.
        guard let header = frontMatterHeader, input == .newTag ? header.addsTag : header.addsField, !hasKeyboard(input, in: header) else {
            return
        }
        let text = Self.entered(header.host.field(for: input)?.stringValue ?? "", in: input).trimmingCharacters(in: .whitespaces)
        let value = input == .newField ? newFieldText(.newFieldValue) : ""
        if input == .newTag {
            header.addsTag = false
        } else {
            header.addsField = false
        }
        header.shown = nil
        engine.mounted[0]?.generation = -1
        let edit: FrontMatterEdit = input == .newTag ? .addTag(text) : .addField(name: text, value: value)
        // What the press selected across blocks, or whole, stays, past the front matter the commit can make.
        let (selected, blocks) = (engine.selection, engine.blockSelection)
        let count = engine.document?.leaves.count ?? 0
        if text.isEmpty || !commitFrontMatter(edit, named: input == .newTag ? "Add Tag" : "Add Field") {
            if !text.isEmpty || !value.isEmpty {
                NSSound.beep()
            }
            refreshFrontMatterHeader()
            return
        }
        let shift = (engine.document?.leaves.count ?? count) - count
        let shifted = { (place: DocumentPosition) in DocumentPosition(index: place.index + shift, offset: place.offset) }
        if let selected, engine.selection == nil {
            select(anchor: shifted(selected.anchor), focus: shifted(selected.focus))
        } else if let blocks, engine.blockSelection == nil {
            selectBlocks(BlockSelection(anchor: blocks.anchor + shift, focus: blocks.focus + shift), revealing: false)
        }
    }

    /// Runs `work` on the main queue's next turn, or, while a press is followed then, once it ends: work that changes
    /// the header's height would move the text the press that took the keyboard is placing the caret in, or selecting from.
    private func afterPressEnds(_ work: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if isFollowingPress {
                afterPress.append(work)
            } else {
                work()
            }
        }
    }

    /// Commits the new tag as a key ends its input's editing. Returns false when it's done with: Esc, or a key in an empty
    /// input, closes it, and an edit refused beeps.
    private func commitNewTag(_ tag: String, end: FrontMatterInputEnd) -> Bool {
        if end == .escaped || tag.isEmpty {
            closeAdding(.newTag, leaving: end)
            return false
        }
        guard commitFrontMatter(.addTag(tag), named: "Add Tag") else {
            NSSound.beep()
            return false
        }
        return true
    }

    /// Takes a tag or a field off: the keyboard, in the row that goes, goes back to the note.
    func removeFrontMatter(_ edit: FrontMatterEdit, named name: String) {
        if case .removeField(let id) = edit, let field = frontMatterHeader?.host.editingField, field.input == .value(id) {
            // Not committed first: that would be a step of its own, which undoing the removal would bring back.
            abortEditing(field)
            leaveFrontMatterHeader()
        }
        if !commitFrontMatter(edit, named: name) {
            NSSound.beep()
        }
    }

    /// Ends `field`'s editing, dropping what's typed: it shows what the file holds again, which a save may have
    /// committed from it as it was typed in, and the header's content not changing since, no new root view would put back.
    func abortEditing(_ field: FrontMatterInputField) {
        _ = field.abortEditing()
        if case .value(let id)? = field.input {
            field.stringValue = frontMatterHeader?.host.content.rows.first { $0.id == id }?.value ?? field.stringValue
        } else {
            field.stringValue = ""
        }
        setFrontMatterValueHeld(false)
        fitFrontMatterInput(field)
    }

    private func setFrontMatterValueHeld(_ held: Bool) {
        guard let header = frontMatterHeader, header.holdsValue != held else {
            return
        }
        header.holdsValue = held
        controller?.onComposingChange?(controller?.isComposing ?? held)
    }

    /// Opens `input`, from the header's own button, or `scrolling` to the header from a command.
    func beginAdding(_ input: FrontMatterInput, scrolling: Bool = false) {
        commitMarkedText()
        guard isEditable, let first = engine.document?.leaves.first, first.kind != .frontMatter || engine.showsFrontMatterHeader(first) else {
            return
        }
        let header = frontMatterHeaderSession()
        guard scrolling || !header.host.isHidden else {
            return
        }
        // Not given the keyboard again when it has it: that would end its editing, as leaving it.
        if hasKeyboard(input, in: header) {
            if scrolling {
                engine.scroll(to: nil)
            }
            return
        }
        // A pending header that closed its input stayed hidden, keeping the input and what was typed in it.
        if !(input == .newTag ? header.addsTag : header.addsField) {
            for each in input == .newTag ? [input] : [.newField, .newFieldValue] {
                header.host.field(for: each)?.stringValue = ""
            }
        }
        if input == .newTag {
            header.addsTag = true
        } else {
            header.addsField = true
        }
        if !scrolling {
            // The header's own button: Esc goes below it, not back to where an earlier command came from.
            header.returnTo = nil
        }
        if scrolling {
            header.shown = nil
            engine.mounted[0]?.generation = -1
            engine.scroll(to: nil)
        } else {
            refreshFrontMatterHeader()
        }
        if let field = header.host.field(for: input) {
            window?.makeFirstResponder(field)
        }
    }

    /// Takes the new tag's or field's input away, the keyboard going on as the key that ended it says first: an input
    /// removed while it has it would drop it to the window.
    func closeAdding(_ input: FrontMatterInput, leaving end: FrontMatterInputEnd) {
        switch end {
        case .tabbed, .backtabbed:
            move(from: input, end, closing: true)
        case .returned, .escaped:
            leaveFrontMatterHeader()
        case .left:
            // `frontMatterInputEnded` hands a `.left` end to `commitLeft` instead.
            return
        }
        removeAddingInput(input)
    }

    func removeAddingInput(_ input: FrontMatterInput) {
        // One that took the keyboard back meanwhile stays: removed, it would drop the keyboard to the window.
        guard let header = frontMatterHeader, input == .newTag ? header.addsTag : header.addsField, !hasKeyboard(input, in: header) else {
            return
        }
        if input == .newTag {
            header.addsTag = false
        } else {
            header.addsField = false
        }
        refreshFrontMatterHeader()
    }

    /// Moves the keyboard on from `input` as `end` says: Return to the next field's value, Tab and Shift-Tab to the next
    /// or previous input, and past the last, or by Esc, back to the note. Shift-Tab from the first stays, unless the
    /// input is `closing`.
    private func move(from input: FrontMatterInput, _ end: FrontMatterInputEnd, closing: Bool = false) {
        guard end != .left else {
            return
        }
        let next = self.input(after: input, end)
        if next == nil, end == .backtabbed, !closing {
            return
        }
        focus(next)
    }

    /// The input `end` moves the keyboard on to from `input`, nil past the first or last. The new field's row is left
    /// whole, as it goes once left.
    func input(after input: FrontMatterInput, _ end: FrontMatterInputEnd) -> FrontMatterInput? {
        guard let host = frontMatterHeader?.host else {
            return nil
        }
        var inputs = host.inputs().filter { $0 == input || !($0.isNewField && input.isNewField) }
        if end == .returned {
            inputs = inputs.filter { $0 == input || $0.isValue }
        }
        let position = inputs.firstIndex(of: input)
        switch end {
        case .returned, .tabbed:
            return position.flatMap { $0 + 1 < inputs.count ? inputs[$0 + 1] : nil }
        case .backtabbed:
            return position.flatMap { $0 > 0 ? inputs[$0 - 1] : nil }
        case .escaped, .left:
            return nil
        }
    }

    /// Gives `input` the keyboard, or with none, the note.
    func focus(_ input: FrontMatterInput?) {
        if let input, let field = frontMatterHeader?.host.field(for: input) {
            window?.makeFirstResponder(field)
        } else {
            leaveFrontMatterHeader()
        }
    }

    /// Whether `input` has the keyboard, or for the new field's, either of its row's.
    func hasKeyboard(_ input: FrontMatterInput, in header: FrontMatterHeaderSession) -> Bool {
        guard let editing = header.host.editingField?.input else {
            return false
        }
        return editing == input || (editing.isNewField && input.isNewField)
    }

    /// The keyboard goes back to the note: where a command opened the header from, else below the header; with nothing
    /// there, to the canvas.
    func leaveFrontMatterHeader() {
        if let back = frontMatterReturnPosition() {
            placeCaretOrTakeKeyboard(at: back)
            return
        }
        let below = caretPastFrontMatterHeader(DocumentPosition(index: 0, offset: 0))
        if below.index > 0 || engine.document?.leaves.first?.kind != .frontMatter {
            placeCaretOrTakeKeyboard(at: below)
        } else {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Shows the header afresh, measured again, keeping the place: its inputs changed.
    func refreshFrontMatterHeader() {
        guard let header = frontMatterHeader else {
            return
        }
        header.shown = nil
        engine.mounted[0]?.generation = -1
        engine.tileBlocks(keeping: engine.captureAnchor(engine.columnGeometry()))
    }
}

private extension FrontMatterInput {
    var isValue: Bool {
        if case .value = self {
            return true
        }
        return false
    }
}
