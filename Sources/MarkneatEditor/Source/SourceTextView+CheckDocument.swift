import AppKit
import MarkneatEditorCore

/// Check Document Now (⌘;), Show Spelling and Grammar (⌘:), and the spelling panel's Find Next in source mode: the next
/// misspelling in prose, which alone the view marks (`SourceTextView+Spelling.swift`), as the rendered view finds its
/// next (`SpellingSearch`), rather than AppKit's next, which may be in code.
extension SourceTextView {
    override func checkSpelling(_ sender: Any?) {
        checkSpellingInDocument(fromStart: false)
    }

    /// Show Spelling and Grammar: the panel, and the misspelling selected or the next in it.
    override func showGuessPanel(_ sender: Any?) {
        guard isEditable else {
            return
        }
        documentCheck.panel.show()
        checkSpellingInDocument(fromStart: true)
    }

    /// Selects the next misspelling from the selection's end, or, `fromStart`, its start, and shows it in the panel.
    private func checkSpellingInDocument(fromStart: Bool) {
        guard isEditable, let highlighter, let textStorage else {
            return
        }
        // Marked text would be read as typed, and left marked away from the selection.
        controller?.finishComposition()
        if documentCheck.panelLearnedWord() {
            // This view checks what it shows again too, as it follows its own notice.
            NotificationCenter.default.post(name: .learnedWordsDidChange, object: self)
        }
        let selected = selectedRange()
        let text = SourceSpellingText(text: textStorage.mutableString, highlighter: highlighter, edits: highlighter.edits)
        let grammar = isContinuousSpellCheckingEnabled && isGrammarCheckingEnabled
        // The keyboard leaving for the find bar or the sidebar is going on too (the spelling panel takes none from it).
        let responder = window?.firstResponder
        documentCheck.start(
            SpellingSearch(text: text, tag: spellCheckerDocumentTag, grammar: grammar),
            from: fromStart ? selected.location : NSMaxRange(selected),
            moved: { [weak self, weak responder] in
                self.map { $0.window?.firstResponder !== responder || $0.selectedRange() != selected } ?? true
            },
            select: { [weak self] range in
                self?.setSelectedRange(range)
                self?.scrollRangeToVisible(range)
            }
        )
    }
}

/// Source mode's text as a spelling search reads it: whole lines at a time, as it is now, until an edit; a line far
/// longer than a run is cut at a space.
struct SourceSpellingText: SpellingSearchText {
    /// The view's text storage's own string, read as the search goes, not a copy of a file's worth.
    let text: NSString
    let highlighter: SourceHighlighter
    /// The highlighter's count of edits as the search started.
    let edits: Int

    var length: Int { text.length }
    var isCurrent: Bool { highlighter.edits == edits }

    /// The line holding `offset`, or in a line far longer, the words around it: a search starts there and ends there
    /// again, so a long line isn't read whole, or checked from its start, for each one.
    func unit(containing offset: Int) -> Range<Int> {
        guard offset < text.length else {
            return text.length..<text.length
        }
        let reach = 4_096
        let before = NSRange(location: max(offset - reach, 0), length: offset - max(offset - reach, 0))
        let after = NSRange(location: offset, length: min(reach, text.length - offset))
        var lower = offset
        if let lineStart = found(.newlines, in: before, backwards: true) {
            lower = NSMaxRange(lineStart)
        } else if before.location == 0 {
            lower = 0
        } else if let space = found(.whitespaces, in: before, backwards: true) {
            lower = NSMaxRange(space)
        }
        var upper = NSMaxRange(after)
        if let lineEnd = found(.newlines, in: after, backwards: false) {
            upper = NSMaxRange(lineEnd)
        } else if upper < text.length, let space = found(.whitespaces, in: after, backwards: false) {
            upper = NSMaxRange(space)
        }
        return lower..<upper
    }

    private func found(_ characters: CharacterSet, in range: NSRange, backwards: Bool) -> NSRange? {
        let found = text.rangeOfCharacter(from: characters, options: backwards ? .backwards : [], range: range)
        return found.location == NSNotFound ? nil : found
    }

    func chunk(from offset: Int, length: Int, upTo limit: Int) -> SpellingSearch.Chunk {
        var end = min(offset + length, limit)
        if end < limit {
            // On to the line's end (none further at a line's start), if it's near; looked for no further, so a long
            // line isn't read whole for each run.
            let near = NSRange(location: end - 1, length: min(length, limit - end) + 1)
            let lineEnd = text.rangeOfCharacter(from: .newlines, options: [], range: near)
            if lineEnd.location != NSNotFound {
                end = NSMaxRange(lineEnd)
            } else if end - offset > 1 {
                let space = text.rangeOfCharacter(
                    from: .whitespaces, options: .backwards, range: NSRange(location: offset + 1, length: end - offset - 1)
                )
                end = space.location == NSNotFound ? end : NSMaxRange(space)
            }
        }
        let range = NSRange(location: offset, length: end - offset)
        return SpellingSearch.Chunk(start: offset, length: range.length, text: text.substring(with: range))
    }

    func marks(_ range: NSRange) -> Bool {
        NSMaxRange(range) <= text.length && highlighter.proseRuns(in: range, of: text) == [range]
    }
}
