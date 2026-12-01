import AppKit

/// Spelling and grammar as the person types, in blocks of prose (`TextBlockView+Spelling.swift`), on as the app's
/// settings say. A block's context menu turns them over through those settings too, for every window at once, as source
/// mode's does.
extension BlockListView {
    /// Checks spelling, and grammar, in the blocks of prose shown now and from now on.
    func checkText(spelling: Bool, grammar: Bool) {
        guard spelling != self.spelling.checksSpelling || grammar != self.spelling.checksGrammar else {
            return
        }
        self.spelling.checksSpelling = spelling
        self.spelling.checksGrammar = grammar
        self.spelling.forgetChecks()
        for block in mounted.values {
            block.view.followTextChecking(editable: block.view.isEditable)
            checkSpelling(of: block.view)
        }
    }

    /// A block's context menu's Spelling and Grammar ▸ Check Spelling While Typing, or Check Grammar With Spelling: turns
    /// it over here, and in the app's settings.
    func toggleTextChecking(grammar: Bool) {
        if grammar {
            checkText(spelling: spelling.checksSpelling, grammar: !spelling.checksGrammar)
            controller?.onGrammarChange?(spelling.checksGrammar)
        } else {
            checkText(spelling: !spelling.checksSpelling, grammar: spelling.checksGrammar)
            controller?.onSpellingChange?(spelling.checksSpelling)
        }
    }

    /// The toggles show the list's settings, not the view with the keyboard's: a code block's view checks nothing.
    func validateTextChecking(_ item: any NSValidatedUserInterfaceItem) -> Bool? {
        switch item.action {
        case #selector(NSTextView.toggleContinuousSpellChecking(_:)):
            (item as? NSMenuItem)?.state = spelling.checksSpelling ? .on : .off
            return true
        case #selector(NSTextView.toggleGrammarChecking(_:)):
            (item as? NSMenuItem)?.state = spelling.checksGrammar ? .on : .off
            return true
        case #selector(NSTextView.toggleAutomaticSpellingCorrection(_:)):
            // It would turn on in the one view with the keyboard, which shows other blocks next.
            (item as? NSMenuItem)?.state = .off
            return false
        default:
            return nil
        }
    }

    /// Checks `view`'s text as it's shown, or as the keyboard `leaving` it leaves: with the marks a check of the same text
    /// found, or once a check off the main actor is done, if the view still shows that text, kept for any that shows it.
    /// A check that a word ignored or learned, a setting, or another file's controller overtook meanwhile is made again,
    /// if the view still shows its text.
    func checkSpelling(of view: TextBlockView, leaving: Bool = false) {
        guard view.isContinuousSpellCheckingEnabled else {
            return
        }
        let text = view.string
        if let marks = spelling.checks[text] {
            view.showSpelling(marks, leaving: leaving)
            return
        }
        let version = view.textVersion
        let generation = spelling.generation
        var types = NSTextCheckingResult.CheckingType.spelling.rawValue
        if view.isGrammarCheckingEnabled {
            types |= NSTextCheckingResult.CheckingType.grammar.rawValue
        }
        let show = { @MainActor [weak self, weak view] (marks: [SpellingMark]) in
            guard let self else {
                return
            }
            let shown = view.flatMap { $0.list === self && $0.textVersion == version ? $0 : nil }
            guard spelling.generation == generation else {
                shown.map { checkSpelling(of: $0) }
                return
            }
            spelling.remember(marks, for: text)
            shown?.showSpelling(marks)
        }
        var options: [NSSpellChecker.OptionKey: Any] = [:]
        if #available(macOS 27, *), view.isGrammarCheckingEnabled {
            // Otherwise only the grammar results found quickly, which would be kept as the text's.
            options[.waitForAllGrammarCheckingResultsKey] = true
        }
        let range = NSRange(location: 0, length: (text as NSString).length)
        NSSpellChecker.shared.requestChecking(
            of: text, range: range, types: types, options: options, inSpellDocumentWithTag: view.spellCheckerDocumentTag
        ) { @Sendable _, results, _, _ in
            let marks = SpellingMark.marks(in: results)
            DispatchQueue.main.async {
                show(marks)
            }
        }
    }

    /// Takes up the words ignored in `view`'s spell checker document (Ignore Spelling, in its context menu or the spelling
    /// panel) as the file's, and checks every block shown again when that, or whether `word` (noted as a context menu
    /// opened) is learned, changed: AppKit marks or unmarks it in that block alone. Each block's whole text is checked,
    /// whose language a word alone may not tell (`tabel` is Danish).
    func spellingDidChange(in view: TextBlockView, word: (word: String, learned: Bool)?) {
        var changed = word.map { NSSpellChecker.shared.hasLearnedWord($0.word) != $0.learned } ?? false
        // A view that checks nothing may hold another file's words: only views that check take their file's.
        if let controller, view.isContinuousSpellCheckingEnabled {
            let ignored = NSSpellChecker.shared.ignoredWords(inSpellDocumentWithTag: view.spellCheckerDocumentTag) ?? []
            let added = ignored.filter { !controller.ignoredWords.contains($0) }
            controller.ignoredWords += added
            changed = changed || !added.isEmpty
        }
        if changed {
            spellingFileDidChange()
        }
    }

    /// The words ignored, or the controller, changed: every block shown takes the file's ignored words and is checked
    /// again, and checks kept by text are forgotten. Blocks shown before another file's controller is attached took the
    /// last file's words (`MarkdownEditorView.updateNSView`, though the app gives each file a view of its own).
    func spellingFileDidChange() {
        spelling.forgetChecks()
        for block in mounted.values where block.view.isContinuousSpellCheckingEnabled {
            block.view.takeIgnoredWords()
            checkSpelling(of: block.view)
        }
    }
}

/// A list's spelling: whether it checks, and what checking its blocks found (`BlockListView+Spelling.swift`).
struct BlockListSpelling {
    /// Whether blocks of prose check spelling, and grammar, as the person types: the app's settings.
    var checksSpelling = false
    var checksGrammar = false
    /// The word under a block's context menu as it opened, and whether it was learned then (`TextBlockView+Spelling.swift`).
    var wordInMenu: (word: String, learned: Bool)?
    /// What checking blocks' texts found, by text, and how many characters those come to.
    private(set) var checks: [String: [SpellingMark]] = [:]
    private var checked = 0
    /// How many times `checks` were forgotten as what makes a word misspelled changed (a word ignored or learned, a
    /// setting, another file), which a check under way when they were is made again for.
    private(set) var generation = 0
    /// How many characters of text `checks` keeps.
    static let limit = 1_000_000

    mutating func forgetChecks() {
        checks.removeAll()
        checked = 0
        generation += 1
    }

    /// Keeps `marks`, what checking `text` found, for a block showing the same text again: forgetting every text kept
    /// once they come to `limit` characters, as a scroll through a long file would keep one for each block.
    mutating func remember(_ marks: [SpellingMark], for text: String) {
        let length = (text as NSString).length
        if checked + length > Self.limit {
            checks.removeAll()
            checked = 0
        }
        checks[text] = marks
        checked += length
    }
}

extension SpellingMark {
    /// The marks a check's `results` call for: each misspelled word's, and each grammar detail's.
    nonisolated static func marks(in results: [NSTextCheckingResult]) -> [SpellingMark] {
        let spelling = NSAttributedString.SpellingState.spelling.rawValue
        let grammar = NSAttributedString.SpellingState.grammar.rawValue
        return results.flatMap { result -> [SpellingMark] in
            switch result.resultType {
            case .spelling:
                return [SpellingMark(range: result.range, state: spelling)]
            case .grammar:
                let details = (result.grammarDetails ?? []).compactMap { ($0[NSGrammarRange] as? NSValue)?.rangeValue }
                let ranges = details.isEmpty ? [result.range] : details.map {
                    NSRange(location: result.range.location + $0.location, length: $0.length)
                }
                return ranges.map { SpellingMark(range: $0, state: grammar) }
            default:
                return []
            }
        }
    }
}
