import AppKit
import MarkneatEditorCore
import MarkneatKit

/// Spelling and grammar in a block, in editable prose only: a paragraph's, a heading's, or a table row's cells, never
/// code, a link, or source shown as written, and not a read-only file's. AppKit checks what's typed in the block with the
/// keyboard; the list checks each block as it's shown, and as the keyboard leaves it (`BlockListView+Spelling.swift`),
/// since AppKit doesn't check a pooled view's new text reliably (not when it's no longer than the text it replaced), and
/// leaves the word at a view's insertion point unmarked as the word being typed, which in a block without the keyboard
/// is wherever its text left the selection (its end).
///
/// AppKit keeps a view's ignored words in a spell checker document of the view's own (`spellCheckerDocumentTag`), which
/// a pooled view would take on to other blocks and files: each block's holds its file's (`EditorController.ignoredWords`)
/// as it's shown, and a word ignored in one block is taken up by the file, and every block.
extension TextBlockView {
    /// Checks as the list says when the block is `editable` prose (`isInline`, which the list sets first), with the
    /// words its file ignores: as the block is shown, before its text goes in, and as the settings change. Takes the
    /// view's marks off first, which the list's check shows again.
    package func followTextChecking(editable: Bool) {
        let spelling = editable && isInline && list?.spelling.checksSpelling == true
        let grammar = spelling && list?.spelling.checksGrammar == true
        if spelling {
            takeIgnoredWords()
        }
        // Only a view that checked has marks. AppKit's own clearing, as checking turns off, is ignored without the
        // keyboard (`setSpellingState`).
        if isContinuousSpellCheckingEnabled {
            showSpelling([])
        }
        if isContinuousSpellCheckingEnabled != spelling {
            isContinuousSpellCheckingEnabled = spelling
        }
        if isGrammarCheckingEnabled != grammar {
            isGrammarCheckingEnabled = grammar
        }
    }

    /// Gives the view's spell checker document its file's ignored words, and no others.
    func takeIgnoredWords() {
        guard let words = list?.controller?.ignoredWords else {
            NSSpellChecker.shared.setIgnoredWords([], inSpellDocumentWithTag: spellCheckerDocumentTag)
            return
        }
        words.give(toSpellDocumentWithTag: spellCheckerDocumentTag)
    }

    /// AppKit marks each misspelled word, and the phrases grammar flags, in the block with the keyboard: none of them in
    /// code, a link, or source shown as written, and no misspelled word whose letters run on into one (``word`code` ``),
    /// which the checker reads as one word with it. In a block without the keyboard, the list's check is the one shown
    /// (`showSpelling`): AppKit's, as it checks text it was given, would clear the block's marks, and leave the word at
    /// its selection unmarked.
    override func setSpellingState(_ value: Int, range: NSRange) {
        guard window?.firstResponder === self else {
            return
        }
        guard value != 0, let textStorage, NSMaxRange(range) <= textStorage.length else {
            super.setSpellingState(value, range: range)
            return
        }
        for (run, state) in Self.prose(of: value, range, in: textStorage) {
            super.setSpellingState(state, range: run)
        }
    }

    /// Shows `marks`, a check of the view's whole text, in place of the marks it had. With the keyboard, through AppKit,
    /// which leaves the word being typed at the caret unmarked; without it, or as it's `leaving`, directly, as AppKit
    /// leaves unmarked the word at a selection no one sees.
    func showSpelling(_ marks: [SpellingMark], leaving: Bool = false) {
        guard let layoutManager, let textStorage else {
            return
        }
        let throughAppKit = !leaving && window?.firstResponder === self
        layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: NSRange(location: 0, length: textStorage.length))
        for mark in marks where NSMaxRange(mark.range) <= textStorage.length {
            if throughAppKit {
                setSpellingState(mark.state, range: mark.range)
                continue
            }
            for (run, state) in Self.prose(of: mark.state, mark.range, in: textStorage) {
                // As AppKit asks its delegate.
                let state = delegate?.textView?(self, shouldSetSpellingState: state, range: run) ?? state
                if state != 0 {
                    layoutManager.addTemporaryAttribute(.spellingState, value: state, forCharacterRange: run)
                }
            }
        }
    }

    /// The runs of `range` to mark `state` (`SpellingMark.runs`), its prose those outside code, a link, or source shown as
    /// written.
    private static func prose(of state: Int, _ range: NSRange, in text: NSAttributedString) -> [(NSRange, Int)] {
        var runs: [NSRange] = []
        text.enumerateAttributes(in: range) { attributes, run, _ in
            guard isProse(attributes) else {
                return
            }
            if let last = runs.last, NSMaxRange(last) == run.location {
                runs[runs.count - 1].length += run.length
            } else {
                runs.append(run)
            }
        }
        return SpellingMark.runs(of: state, range, prose: runs)
    }

    private static func isProse(_ attributes: [NSAttributedString.Key: Any]) -> Bool {
        attributes.allSatisfy { key, value in
            guard let token = value as? SpanToken else {
                return key != .link && key != .attachment
            }
            switch token.style {
            case .code, .link, .image, .footnoteReference, .raw:
                return false
            default:
                return true
            }
        }
    }

    /// The context menu's Spelling and Grammar toggles turn checking over in every block, and in the app's settings,
    /// rather than in this view alone, which shows other blocks next.
    override func toggleContinuousSpellChecking(_ sender: Any?) {
        list?.toggleTextChecking(grammar: false)
    }

    override func toggleGrammarChecking(_ sender: Any?) {
        list?.toggleTextChecking(grammar: true)
    }

    /// The spelling panel's Ignore, which ignores the word in this view's document: the file takes it up. A view that
    /// checks nothing may hold another file's words, so it takes its own file's first (Check Document Now checks with
    /// checking off too).
    override func ignoreSpelling(_ sender: Any?) {
        takeIgnoredWords()
        super.ignoreSpelling(sender)
        list?.spellingDidChange(in: self, word: nil, holdsFilesWords: true)
    }

    /// Check Document Now, and the spelling panel's Find Next: over the whole document, not this block alone.
    override func checkSpelling(_ sender: Any?) {
        list?.checkSpellingInDocument()
    }

    /// Show Spelling and Grammar: the panel, and the misspelling selected or the next in the whole document.
    override func showGuessPanel(_ sender: Any?) {
        list?.showSpellingPanel()
    }

    /// Notes the word under the pointer, and whether it's learned, for `didCloseMenu(_:with:)`.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        list?.spelling.wordInMenu = characterIndex(under: event).flatMap { offset in
            let range = selectionRange(forProposedRange: NSRange(location: offset, length: 0), granularity: .selectByWord)
            let word = (string as NSString).substring(with: range)
            return word.isEmpty ? nil : (word, NSSpellChecker.shared.hasLearnedWord(word))
        }
    }

    /// Ignore, Learn, or Unlearn Spelling in the context menu changes the word in this block alone: once the item has
    /// run, the file and its other blocks follow (`BlockListView.spellingDidChange(in:word:)`).
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        guard let list else {
            return
        }
        let noted = list.spelling.wordInMenu
        list.spelling.wordInMenu = nil
        // The chosen item runs once the menu has closed.
        DispatchQueue.main.async { [weak self, weak list] in
            if let self, let list, self.list === list {
                list.spellingDidChange(in: self, word: noted)
            }
        }
    }
}

/// A misspelled word, or a phrase grammar flags, in a block's text: its range there, and its `NSAttributedString.SpellingState`.
nonisolated struct SpellingMark: Sendable {
    let range: NSRange
    let state: Int

    /// The runs of `range` to mark `state`, given its `prose` runs, in order: all of it when it's all prose; only its
    /// prose, as grammar's, when it reaches into anything else. A misspelled word whose letters run on into code
    /// (``word`code` ``) is one the checker read as one word with it.
    static func runs(of state: Int, _ range: NSRange, prose: [NSRange]) -> [(NSRange, Int)] {
        if prose == [range] {
            return [(range, state)]
        }
        let grammar = state & ~NSAttributedString.SpellingState.spelling.rawValue
        return grammar == 0 ? [] : prose.map { ($0, grammar) }
    }
}
