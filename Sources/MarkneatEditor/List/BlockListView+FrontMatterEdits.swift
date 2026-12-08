import AppKit
import MarkneatKit

/// Editing front matter in its header (`FrontMatter/`): a value commits as its input's editing ends, each change one
/// undo step in the document's history, while typing in an input undoes in `fieldsUndoManager`.
extension BlockListView {
    var frontMatterHeaderHasKeyboard: Bool {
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
        guard isEditable, let document, let header = frontMatterHeader, document.frontMatterFields() == header.fields else {
            return false
        }
        if document.leaves.first?.kind != .frontMatter {
            // Makes the front matter, a leaf added: tried on a copy first, as one refused records no step.
            var tried = document
            guard tried.editFrontMatter(edit) else {
                return false
            }
            return commitStructural(touching: 0, named: name, diffing: true) {
                $0.editFrontMatter(edit)
            }
        }
        // Set by the change, and read once it's made (`changing` is an autoclosure): an edit that changes nothing records
        // no step.
        var changed: [Int]?
        return commitStructural(touching: 0, named: name, changing: changed ?? []) {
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
        let text = Self.singleLine(editor.string)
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
            header.newTag = Self.singleLine(text)
            if width(header.newTag) != before {
                refreshFrontMatterHeader()
            }
            return
        }
        guard case .value(let id) = input, let row = frontMatterHeader?.host.content.rows.first(where: { $0.id == id }) else {
            return
        }
        setFrontMatterValueHeld(Self.singleLine(text) != row.value)
    }

    /// Ends the header's editing as it hides or shows other front matter: what's typed in an input commits, unless
    /// `discarding`, and the canvas takes the keyboard it had; the new tag's and new field's inputs go.
    func finishFrontMatterEditing(discarding: Bool) {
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
            mounted[0]?.generation = -1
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
        concealSource(unlessShowing: nil)
        selection = nil
        blockSelection = nil
    }

    func frontMatterInputEnded(_ input: FrontMatterInput, text: String, end: FrontMatterInputEnd) {
        guard let header = frontMatterHeader else {
            return
        }
        let text = Self.singleLine(text)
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
            guard text == row.value || commitFrontMatter(.setValue(id, value: text), named: "Change Field") else {
                NSSound.beep()
                return
            }
            move(from: input, end)
        case .newTag where end == .left, .newField where end == .left:
            // Once the press that took the keyboard ends: what it commits, and its input going, change the header's
            // height, which would move the text the press is placing the caret in, or selecting from.
            afterPressEnds { [weak self] in
                self?.commitLeft(input)
            }
        case .newTag:
            let tag = text.trimmingCharacters(in: .whitespaces)
            guard commitAdding(.newTag, end: end, isEmpty: tag.isEmpty, edit: .addTag(tag), named: "Add Tag") else {
                return
            }
            if end == .returned {
                // Another tag can follow straight away.
                header.host.field(for: .newTag)?.stringValue = ""
            } else {
                closeAdding(.newTag, leaving: end)
            }
        case .newField:
            newFieldEnded(named: text.trimmingCharacters(in: .whitespaces), end: end, in: header)
        }
    }

    private func newFieldEnded(named name: String, end: FrontMatterInputEnd, in header: FrontMatterHeaderSession) {
        guard commitAdding(.newField, end: end, isEmpty: name.isEmpty, edit: .addField(name: name, value: ""), named: "Add Field") else {
            return
        }
        // The new field's value takes the keyboard before the name's input goes.
        if let added = header.host.content.rows.last(where: { $0.id.key == name }), let field = header.host.field(for: .value(added.id)) {
            window?.makeFirstResponder(field)
        } else {
            leaveFrontMatterHeader()
        }
        closeAdding(.newField, leaving: .left)
    }

    /// Commits what the new tag's or field's input holds once the keyboard left it, its input going first, so the
    /// header changes height once: read now, as it may have been left more than once.
    private func commitLeft(_ input: FrontMatterInput) {
        // One that took the keyboard back meanwhile stays, and commits as it ends again.
        guard let header = frontMatterHeader, input == .newTag ? header.addsTag : header.addsField, header.host.editingField?.input != input else {
            return
        }
        let text = Self.singleLine(header.host.field(for: input)?.stringValue ?? "").trimmingCharacters(in: .whitespaces)
        if input == .newTag {
            header.addsTag = false
        } else {
            header.addsField = false
        }
        header.shown = nil
        mounted[0]?.generation = -1
        let edit: FrontMatterEdit = input == .newTag ? .addTag(text) : .addField(name: text, value: "")
        // What the press selected across blocks, or whole, stays, past the front matter the commit can make.
        let (selected, blocks) = (selection, blockSelection)
        let count = document?.leaves.count ?? 0
        if text.isEmpty || !commitFrontMatter(edit, named: input == .newTag ? "Add Tag" : "Add Field") {
            if !text.isEmpty {
                NSSound.beep()
            }
            refreshFrontMatterHeader()
            return
        }
        let shift = (document?.leaves.count ?? count) - count
        let shifted = { (place: DocumentPosition) in DocumentPosition(index: place.index + shift, offset: place.offset) }
        if let selected, selection == nil {
            select(anchor: shifted(selected.anchor), focus: shifted(selected.focus))
        } else if let blocks, blockSelection == nil {
            selectBlocks(BlockSelection(anchor: blocks.anchor + shift, focus: blocks.focus + shift), revealing: false)
        }
    }

    /// Runs `work` on the main queue's next turn, or, while a press is followed then, once it ends.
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

    /// Commits what the new tag's or field's input holds as Return or Tab ends its editing. Returns false when it's done
    /// with: Esc, or Return or Tab in an empty input, closes it, and an edit refused beeps.
    private func commitAdding(_ input: FrontMatterInput, end: FrontMatterInputEnd, isEmpty: Bool, edit: FrontMatterEdit, named name: String) -> Bool {
        if end == .escaped || isEmpty {
            closeAdding(input, leaving: end)
            return false
        }
        guard commitFrontMatter(edit, named: name) else {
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
    private func abortEditing(_ field: FrontMatterInputField) {
        _ = field.abortEditing()
        if case .value(let id)? = field.input {
            field.stringValue = frontMatterHeader?.host.content.rows.first { $0.id == id }?.value ?? field.stringValue
        } else {
            field.stringValue = ""
        }
        setFrontMatterValueHeld(false)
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
        guard isEditable, let first = document?.leaves.first, first.kind != .frontMatter || showsFrontMatterHeader(first) else {
            return
        }
        let header = frontMatterHeaderSession()
        guard scrolling || !header.host.isHidden else {
            return
        }
        // Not given the keyboard again when it has it: that would end its editing, as leaving it.
        if header.host.editingField?.input == input {
            if scrolling {
                scroll(to: nil)
            }
            return
        }
        // A pending header that closed its input stayed hidden, keeping the input and what was typed in it.
        if !(input == .newTag ? header.addsTag : header.addsField) {
            header.host.field(for: input)?.stringValue = ""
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
            mounted[0]?.generation = -1
            scroll(to: nil)
        } else {
            refreshFrontMatterHeader()
        }
        if let field = header.host.field(for: input) {
            window?.makeFirstResponder(field)
        }
    }

    /// Takes the new tag's or field's input away, the keyboard going on as `end` says first: an input removed while it
    /// has it would drop it to the window. Once the keyboard has left, it goes on the next turn of the run loop, as the
    /// field still finishes its editing.
    private func closeAdding(_ input: FrontMatterInput, leaving end: FrontMatterInputEnd) {
        switch end {
        case .left:
            DispatchQueue.main.async { [weak self] in
                self?.removeAddingInput(input)
            }
            return
        case .tabbed, .backtabbed:
            move(from: input, end, closing: true)
        case .returned, .escaped:
            leaveFrontMatterHeader()
        }
        removeAddingInput(input)
    }

    private func removeAddingInput(_ input: FrontMatterInput) {
        // One that took the keyboard back meanwhile stays: removed, it would drop the keyboard to the window.
        guard let header = frontMatterHeader, input == .newTag ? header.addsTag : header.addsField, header.host.editingField?.input != input else {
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
        guard let host = frontMatterHeader?.host, end != .left else {
            return
        }
        let inputs = end == .returned ? host.inputs().filter(\.isValue) : host.inputs()
        let position = inputs.firstIndex(of: input)
        var next: FrontMatterInput?
        switch end {
        case .returned, .tabbed:
            next = position.flatMap { $0 + 1 < inputs.count ? inputs[$0 + 1] : nil }
        case .backtabbed:
            next = position.flatMap { $0 > 0 ? inputs[$0 - 1] : nil }
            if next == nil, !closing {
                return
            }
        case .escaped, .left:
            next = nil
        }
        if let next, let field = host.field(for: next) {
            window?.makeFirstResponder(field)
        } else {
            leaveFrontMatterHeader()
        }
    }

    /// The keyboard goes back to the note: where a command opened the header from, else below the header; with nothing
    /// there, to the canvas.
    private func leaveFrontMatterHeader() {
        if let back = frontMatterReturnPosition() {
            placeCaretOrTakeKeyboard(at: back)
            return
        }
        let below = caretPastFrontMatterHeader(DocumentPosition(index: 0, offset: 0))
        if below.index > 0 || document?.leaves.first?.kind != .frontMatter {
            placeCaretOrTakeKeyboard(at: below)
        } else {
            window?.makeFirstResponder(canvas)
        }
    }

    /// Shows the header afresh, measured again, keeping the place: its inputs changed.
    private func refreshFrontMatterHeader() {
        guard let header = frontMatterHeader else {
            return
        }
        header.shown = nil
        mounted[0]?.generation = -1
        tileBlocks(keeping: captureAnchor(columnGeometry()))
    }
}

private extension BlockListView {
    /// `text` on one line: a paste can bring line breaks into a single-line field.
    static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ")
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
