import AppKit

/// Spelling and grammar in source mode, as in the rendered view: in prose alone, with the file's ignored words.
extension SourceTextView {
    /// Gives the view's spell checker document its file's ignored words (`SourceEditorController.ignoredWords`), which
    /// the rendered view's blocks take too, and no others.
    func takeIgnoredWords() {
        spellingGeneration += 1
        guard let words = controller?.ignoredWords else {
            NSSpellChecker.shared.setIgnoredWords([], inSpellDocumentWithTag: spellCheckerDocumentTag)
            return
        }
        words.give(toSpellDocumentWithTag: spellCheckerDocumentTag)
    }

    /// AppKit marks each misspelled word, and the phrases grammar flags, in prose alone (`SourceHighlighter.proseRuns`),
    /// as Settings ▸ Editing says: none in code or a link as the lines are colored, and no misspelled word whose letters
    /// run on into one.
    override func setSpellingState(_ value: Int, range: NSRange) {
        guard value != 0, let highlighter, let textStorage, NSMaxRange(range) <= textStorage.length else {
            super.setSpellingState(value, range: range)
            return
        }
        let prose = highlighter.proseRuns(in: range, of: textStorage.string as NSString)
        for (run, state) in SpellingMark.runs(of: value, range, prose: prose) {
            super.setSpellingState(state, range: run)
        }
    }

    /// Correct Spelling Automatically stays off, as in the rendered view: it would correct code and links, which aren't
    /// checked. Check Document Now and Show Spelling and Grammar act as the view's own (`SourceTextView+CheckDocument.swift`):
    /// in a file that can change, and never as Hide Spelling and Grammar, AppKit's title for the item while the panel shows.
    /// Format and Insert items are `validateFormattingItem(_:)`'s.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if let valid = validateFormattingItem(item) {
            return valid
        }
        switch item.action {
        case #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)):
            (item as? NSMenuItem)?.state = .off
            return false
        case #selector(NSText.checkSpelling(_:)), #selector(NSText.showGuessPanel(_:)):
            return isEditable
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    /// The spelling panel's Ignore, which ignores the word in this view's document: the file takes it up.
    override func ignoreSpelling(_ sender: Any?) {
        super.ignoreSpelling(sender)
        spellingGeneration += 1
        controller?.ignoredWords.takeUp(fromSpellDocumentWithTag: spellCheckerDocumentTag)
    }

    /// Notes the word under the pointer, and whether it's learned, for `didCloseMenu(_:with:)`.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        wordInMenu = characterIndex(under: event).flatMap { offset in
            let range = selectionRange(forProposedRange: NSRange(location: offset, length: 0), granularity: .selectByWord)
            let word = (string as NSString).substring(with: range)
            return word.isEmpty ? nil : (word, NSSpellChecker.shared.hasLearnedWord(word))
        }
    }

    /// Ignore, Learn, or Unlearn Spelling in the context menu, which runs once the menu has closed, changes the word in
    /// this view alone: the file takes up a word ignored, and every view of Markneat's is told of one learned or
    /// unlearned (`Notification.Name.learnedWordsDidChange`).
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        let noted = wordInMenu
        wordInMenu = nil
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            if controller?.ignoredWords.takeUp(fromSpellDocumentWithTag: spellCheckerDocumentTag) == true {
                spellingGeneration += 1
            }
            if let noted, NSSpellChecker.shared.hasLearnedWord(noted.word) != noted.learned {
                NotificationCenter.default.post(name: .learnedWordsDidChange, object: self)
            }
        }
    }

    /// Watches for a word learned or unlearned elsewhere, which AppKit tells no other view of: in another of Markneat's
    /// views (`Notification.Name.learnedWordsDidChange`), or in another app, which takes the keyboard from this window,
    /// so it becomes key again after.
    func followSpellingNotices() {
        for name in [NSWindow.didBecomeKeyNotification, .learnedWordsDidChange] {
            NotificationCenter.default.removeObserver(self, name: name, object: nil)
        }
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(learnedWordsMayHaveChanged), name: NSWindow.didBecomeKeyNotification, object: window
            )
            NotificationCenter.default.addObserver(
                self, selector: #selector(learnedWordsMayHaveChanged), name: .learnedWordsDidChange, object: nil
            )
        }
    }

    @objc private func learnedWordsMayHaveChanged() {
        recheckShownSpelling()
    }

    /// Checks the spelling of what's shown again, off the main actor, as a word learned or unlearned elsewhere may change
    /// its marks, and replaces them together once the check is done, so none blink (AppKit's own check keeps the marks it
    /// finds already there): unless the text, the words ignored, or checking changed since, or another such check
    /// started, any of which makes it out of date. Grammar's marks stay as AppKit drew them: neither changes grammar. A
    /// read-only file is left unchecked, as AppKit leaves it. What's off screen keeps its marks until it's edited.
    func recheckShownSpelling() {
        guard isContinuousSpellCheckingEnabled, isEditable, let highlighter, let layoutManager, let textContainer, let textStorage else {
            return
        }
        let rect = visibleRect.offsetBy(dx: -textContainerOrigin.x, dy: -textContainerOrigin.y)
        let shown = layoutManager.characterRange(
            forGlyphRange: layoutManager.glyphRange(forBoundingRect: rect, in: textContainer), actualGlyphRange: nil
        )
        let text = textStorage.string as NSString
        // Whole paragraphs, so no word is cut at the edge of what's shown, unless one is far longer (a long line).
        let paragraphs = text.paragraphRange(for: shown)
        let range = paragraphs.length <= shown.length + 16_384 ? paragraphs : shown
        guard range.length > 0 else {
            return
        }
        spellingGeneration += 1
        let version = (edits: highlighter.edits, generation: spellingGeneration)
        let show = { @MainActor [weak self] (words: [NSRange]) in
            guard let self, self.highlighter?.edits == version.edits, spellingGeneration == version.generation,
                  isContinuousSpellCheckingEnabled, isEditable else {
                return
            }
            replaceSpellingMarks(in: range, with: words.map { NSRange(location: range.location + $0.location, length: $0.length) })
        }
        NSSpellChecker.shared.requestChecking(
            of: text.substring(with: range), range: NSRange(location: 0, length: range.length),
            types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: [:], inSpellDocumentWithTag: spellCheckerDocumentTag
        ) { @Sendable _, results, _, _ in
            let words = SpellingMark.marks(in: results).map(\.range)
            DispatchQueue.main.async {
                show(words)
            }
        }
    }

    /// Takes the spelling bit off every mark in `range`, keeping grammar's (macOS 27 draws AppKit's as its own
    /// proofreading underline), and marks `words` misspelled, those all in prose, over whatever grammar marks they're in.
    private func replaceSpellingMarks(in range: NSRange, with words: [NSRange]) {
        guard let highlighter, let layoutManager, let textStorage, NSMaxRange(range) <= textStorage.length else {
            return
        }
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        for (run, state) in spellingStates(in: range) where state & spelling != 0 {
            if state == spelling {
                layoutManager.removeTemporaryAttribute(.spellingState, forCharacterRange: run)
            } else {
                layoutManager.addTemporaryAttribute(.spellingState, value: state & ~spelling, forCharacterRange: run)
            }
        }
        let text = textStorage.string as NSString
        for word in words where highlighter.proseRuns(in: word, of: text) == [word] {
            for (run, state) in spellingStates(in: word) {
                super.setSpellingState(state | spelling, range: run)
            }
        }
    }

    /// Each run of `range` with its spelling state, 0 where it has none.
    private func spellingStates(in range: NSRange) -> [(NSRange, Int)] {
        guard let layoutManager else {
            return []
        }
        var runs: [(NSRange, Int)] = []
        var location = range.location
        while location < NSMaxRange(range) {
            var run = NSRange()
            let state = layoutManager.temporaryAttribute(
                .spellingState, atCharacterIndex: location, longestEffectiveRange: &run, in: range
            ) as? Int ?? 0
            runs.append((run, state))
            location = max(NSMaxRange(run), location + 1)
        }
        return runs
    }
}
