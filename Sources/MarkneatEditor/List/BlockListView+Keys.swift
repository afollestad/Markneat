import AppKit
import MarkneatEditorCore
import MarkneatKit

/// AppKit's keys into `BlockListEngine`'s (`BlockListEngine+Keys.swift`), and what they need of the list and its blocks.
extension BlockListView {
    /// A key `view` hands the list (`TextBlockView.doCommand(by:)`). Returns whether the list took it.
    func perform(_ selector: Selector, in view: TextBlockView) -> Bool {
        let command = EditorCommand(selector)
        if case .extend = command {
            view.isExtending = true
        }
        defer { view.isExtending = false }
        return engine.perform(command, in: view)
    }

    /// A key the canvas takes while it holds the list's selection or selected blocks. Returns whether it did.
    func performOnSelection(_ selector: Selector) -> Bool {
        let command = EditorCommand(selector)
        if engine.blockSelection == nil, engine.selection != nil, engine.moveCaretBelowFrontMatterHeader(for: command) {
            return true
        }
        // macOS binds ⇧Return to `insertNewline:`, and the block left decides what it is there.
        let breaksLine = command == .newline && canvas.keyEvent?.modifierFlags.contains(.shift) == true
        return engine.performOnSelection(command, breaksLine: breaksLine)
    }

    package func beep() {
        NSSound.beep()
    }

    package func scrollPage(down: Bool) {
        if down {
            canvas.scrollPageDown(nil)
        } else {
            canvas.scrollPageUp(nil)
        }
    }

    package func scrollToDocumentEdge(end: Bool) {
        if end {
            canvas.scrollToEndOfDocument(nil)
        } else {
            canvas.scrollToBeginningOfDocument(nil)
        }
    }

    func performTableCommand(_ sender: Any?) {
        if let command = Self.commandTag(of: sender).flatMap(EditorCommandTag.table) {
            engine.applyTableCommand(command)
        }
    }

    /// Typing over the list's selection: it goes, and the key goes to the caret's block, through its input context, so
    /// an input method composes it as anywhere else. `event` is the key that typed `text`, when a key did.
    func typeOverSelection(_ text: String, event: NSEvent?) {
        guard isEditable, engine.replaceSelection() != nil, let view = window?.firstResponder as? TextBlockView else {
            NSSound.beep()
            return
        }
        if let event, event.type == .keyDown {
            view.keyDown(with: event)
        } else {
            view.insertText(text, replacementRange: view.selectedRange())
        }
    }
}

extension BlockListView {
    /// The block view the keyboard went to while `responder` took one of the commands of a key it was sent: AppKit sends
    /// it the rest (⌥↓'s second) all the same, where they'd act on a selection or segment the first left.
    func keyboardMoved(from responder: NSResponder) -> TextBlockView? {
        guard let view = window?.firstResponder as? TextBlockView, view !== responder, view.list === self else {
            return nil
        }
        return view
    }
}

extension TextBlockView {
    package func selectText(_ range: NSRange, upstream: Bool, startUpstream: Bool) {
        setSelectedRange(range, affinity: upstream || startUpstream ? .upstream : .downstream, stillSelecting: false)
    }

    /// AppKit's one affinity covers both ends, and a double-click or a range set in code gets upstream by default. Only
    /// its own ⇧↑ and ⇧↓ go on from a lower end they left upstream (`lowerEndIsUpstream`); ↑ and ⌘← take that end as the
    /// next line's start, so it counts only during a Shift-move (`isExtending`).
    package func selectionEndIsUpstream(at location: Int) -> Bool {
        let range = selectedRange()
        return selectionAffinity == .upstream
            && (location == NSMaxRange(range) || isExtending && lowerEndIsUpstream && location == range.location)
    }

    package func location(_ location: Int, movedBy move: SelectionMove) -> Int {
        switch move {
        case .paragraphEdge(let forward), .paragraph(let forward):
            // From the text: AppKit's own ⇧⌥↓, tried in a block's view, lands past the line's break.
            return (string as NSString).paragraphEdge(from: location, forward: forward, step: move == .paragraph(forward: forward))
        default:
            break
        }
        let command: Selector? = switch move {
        case .character(let forward):
            forward ? #selector(moveRight(_:)) : #selector(moveLeft(_:))
        case .word(let forward):
            forward ? #selector(moveWordRight(_:)) : #selector(moveWordLeft(_:))
        case .lineEdge(let forward):
            forward ? #selector(moveToEndOfLine(_:)) : #selector(moveToBeginningOfLine(_:))
        case .paragraphEdge, .paragraph, .line, .page, .document:
            nil
        }
        guard let command else {
            return location
        }
        let saved = selectedRange()
        isTryingMove = true
        // AppKit moves no caret in text it can't select, a read-only note's.
        let selects = isSelectable
        if !selects {
            isSelectable = true
        }
        defer {
            if !selects {
                isSelectable = false
            }
            isTryingMove = false
        }
        // On the line it starts: AppKit's own default, where a line wraps, is the end of the one before.
        setSelectedRange(NSRange(location: location, length: 0), affinity: .downstream, stillSelecting: false)
        // Straight to the text view's own move, past `doCommand(by:)`, which would hand it back to the list.
        perform(command, with: nil)
        let result = selectedRange().location
        setSelectedRange(saved)
        return result
    }

    package func performKey(_ command: EditorCommand) {
        // With the key's modifiers, as the block takes it from its own key: ⇧Return is a line break there.
        if let selector = command.selector {
            doCommand(by: selector, modifiers: list?.canvas.keyEvent?.modifierFlags)
        }
    }

    package func insertLineBreak() {
        insertLineBreak(nil)
    }

    package func typeText(_ text: String) {
        insertText(text, replacementRange: selectedRange())
    }

    package var blockLayoutManager: NSLayoutManager? {
        layoutManager
    }

    package var blockTextContainer: NSTextContainer? {
        textContainer
    }

    package var textOrigin: CGPoint {
        textContainerOrigin
    }

    package func insertionIndex(at point: CGPoint) -> Int {
        characterIndexForInsertion(at: point)
    }

    package func canvasRect(fromView rect: CGRect) -> CGRect {
        list?.canvas.convert(rect, from: self) ?? rect
    }

    package func viewPoint(fromCanvas point: CGPoint) -> CGPoint {
        list.map { convert(point, from: $0.canvas) } ?? point
    }

    package var sidewaysHostFrame: CGRect? {
        host?.frame
    }
}
