import AppKit

/// What a spelling search reads (`SpellingSearch`): a text in UTF-16 offsets, a run of whole lines or blocks at a time,
/// and what of it the view checks.
protocol SpellingSearchText {
    var length: Int { get }
    /// Whether the text is still the one the search started on: an edit since moves what it would find.
    var isCurrent: Bool { get }
    /// Where a search from `offset` starts, and ends again once around: the line or block holding it, its break
    /// included, or in a line far longer, the words around it; empty at the text's end.
    func unit(containing offset: Int) -> Range<Int>
    /// From `offset`, where a unit starts or the chunk before ends, the text to check, about `length` long and no
    /// further than `limit`, ending where a line or block does or, in one far longer, at a space; or, where what follows
    /// holds nothing the view checks, how far to pass over it, with no text.
    func chunk(from offset: Int, length: Int, upTo limit: Int) -> SpellingSearch.Chunk
    /// Whether the view marks `range`: all of it prose. A misspelled word whose letters run on into code, or a phrase
    /// grammar flags reaching into a link, is passed over, which the panel's Change would turn into plain text.
    func marks(_ range: NSRange) -> Bool
}

/// Finds the next misspelled word, or phrase grammar flags when `grammar`, that a view marks, from an offset to the end
/// and around from the start: Check Document Now, Show Spelling and Grammar, and the spelling panel's Find Next, over a
/// whole document, as AppKit's own items would check one text view. Each run of text is checked off the main actor, so
/// a misspelling near the start is found quickly and a long file takes few checks. The checker tells each paragraph's
/// language apart in a run, as when checking it alone.
struct SpellingSearch {
    /// A misspelled word, or a phrase grammar flags, in the text's offsets.
    struct Found {
        let range: NSRange
        let word: String
        /// For the spelling panel: the sentence a phrase grammar flags is in, where the phrase is in it, and why.
        let grammar: (sentence: String, phrase: Flagged)?
    }

    enum Outcome {
        case found(Found)
        case nothing
        /// The text changed under the search, or the person went on (`isWanted`).
        case stale
    }

    let text: any SpellingSearchText
    /// The spell checker document holding the words the file ignores.
    let tag: Int
    let grammar: Bool
    /// About how many characters one check takes: few checks for a long file, and a quick stop at a misspelling near
    /// the start.
    var chunkLength = 16_384
    /// Whether what the search finds is still wanted, asked as it goes: the person hasn't gone on.
    var isWanted: () -> Bool = { true }
    /// Called as each check comes back, before what it found is looked at: where tests go on as the person would.
    var afterEachCheck: () -> Void = {}

    /// The first misspelling from `start` to the end, or else from the start up to `start`.
    func next(from start: Int) async -> Outcome {
        let unit = text.unit(containing: start)
        let ahead = await scan(unit.lowerBound..<text.length) { $0 >= start }
        guard case .nothing = ahead else {
            return ahead
        }
        return await scan(0..<unit.upperBound) { $0 < start }
    }

    /// The first misspelling in `range` starting at an offset `accepting` takes.
    private func scan(_ range: Range<Int>, accepting: (Int) -> Bool) async -> Outcome {
        var offset = range.lowerBound
        while offset < range.upperBound {
            guard !Task.isCancelled else {
                return .nothing
            }
            guard text.isCurrent, isWanted() else {
                return .stale
            }
            let chunk = text.chunk(from: offset, length: chunkLength, upTo: range.upperBound)
            guard chunk.length > 0 else {
                break
            }
            offset += chunk.length
            guard let string = chunk.text else {
                // A long run passed over, which the main actor sees past now and then.
                await Task.yield()
                continue
            }
            let results = await check(string)
            afterEachCheck()
            guard text.isCurrent, isWanted() else {
                return .stale
            }
            if let found = first(of: results, in: string as NSString, at: chunk.start, accepting: accepting) {
                return .found(found)
            }
        }
        return .nothing
    }

    private func check(_ string: String) async -> [Result] {
        var types = NSTextCheckingResult.CheckingType.spelling.rawValue
        var options: [NSSpellChecker.OptionKey: Any] = [:]
        if grammar {
            types |= NSTextCheckingResult.CheckingType.grammar.rawValue
            if #available(macOS 27, *) {
                // Otherwise only the grammar results found quickly.
                options[.waitForAllGrammarCheckingResultsKey] = true
            }
        }
        let range = NSRange(location: 0, length: (string as NSString).length)
        return await withCheckedContinuation { continuation in
            NSSpellChecker.shared.requestChecking(
                of: string, range: range, types: types, options: options, inSpellDocumentWithTag: tag
            ) { @Sendable _, results, _, _ in
                continuation.resume(returning: Result.results(of: results))
            }
        }
    }

    /// The first of `results`, a check of `string`, the text from `start`, that `accepting` takes and the view marks.
    private func first(of results: [Result], in string: NSString, at start: Int, accepting: (Int) -> Bool) -> Found? {
        for result in results {
            let range = NSRange(location: start + result.range.location, length: result.range.length)
            guard accepting(range.location), text.marks(range) else {
                continue
            }
            let word = string.substring(with: result.range)
            guard let grammar = result.grammar else {
                return Found(range: range, word: word, grammar: nil)
            }
            return Found(range: range, word: word, grammar: (string.substring(with: grammar.sentence), grammar.phrase))
        }
        return nil
    }
}

extension SpellingSearch {
    /// A run of whole lines or blocks `length` long from `start`: its text to check, or none where it's passed over.
    struct Chunk {
        let start: Int
        let length: Int
        let text: String?
    }

    /// A phrase grammar flags, in its sentence (one of the sentence's details): why, and what it suggests in its place.
    nonisolated struct Flagged: Sendable {
        let range: NSRange
        let description: String?
        let corrections: [String]?
    }

    /// What a check found, as a value that crosses back from the checker: a misspelled word, or a phrase grammar flags
    /// (one for each of a sentence's details) with its sentence, in order.
    nonisolated struct Result: Sendable {
        let range: NSRange
        let grammar: (sentence: NSRange, phrase: Flagged)?

        static func results(of results: [NSTextCheckingResult]) -> [Result] {
            let found = results.flatMap { result -> [Result] in
                switch result.resultType {
                case .spelling:
                    return [Result(range: result.range, grammar: nil)]
                case .grammar:
                    let details = result.grammarDetails ?? []
                    guard !details.isEmpty else {
                        let whole = Flagged(range: NSRange(location: 0, length: result.range.length), description: nil, corrections: nil)
                        return [Result(range: result.range, grammar: (result.range, whole))]
                    }
                    return details.compactMap { detail in
                        guard let range = (detail[NSGrammarRange] as? NSValue)?.rangeValue else {
                            return nil
                        }
                        let phrase = NSRange(location: result.range.location + range.location, length: range.length)
                        return Result(range: phrase, grammar: (result.range, Flagged(
                            range: range, description: detail[NSGrammarUserDescription] as? String,
                            corrections: detail[NSGrammarCorrections] as? [String]
                        )))
                    }
                default:
                    return []
                }
            }
            return found.sorted { $0.range.location < $1.range.location }
        }
    }

    /// Whether `range` lies clear of every one of `others`, which are sorted by where they start and may overlap.
    static func isClear(_ range: NSRange, of others: [NSRange]) -> Bool {
        for other in others {
            guard other.location < NSMaxRange(range) else {
                return true
            }
            if NSMaxRange(other) > range.location {
                return false
            }
        }
        return true
    }
}

/// A view's Check Document Now and spelling panel (`SpellingSearch`): the search under way, and the word the panel
/// shows, which its Learn, telling no view, may have learned since.
@Observable
final class DocumentSpellingCheck {
    /// The search under way, which a newer one cancels.
    private(set) var task: Task<Void, Never>?
    /// The spelling panel, which tests stand in for.
    @ObservationIgnored var panel = SpellingPanel()
    /// Whether the spell checker has learned a word (`NSSpellChecker.hasLearnedWord`), which tests stand in for.
    @ObservationIgnored var isLearned: (String) -> Bool = { NSSpellChecker.shared.hasLearnedWord($0) }
    /// A shorter `SpellingSearch.chunkLength`, for tests.
    @ObservationIgnored var chunkLength: Int?
    /// `SpellingSearch.afterEachCheck`, for tests.
    @ObservationIgnored var afterEachCheck: () -> Void = {}
    /// The misspelled word the panel shows, and whether it was learned as last asked.
    @ObservationIgnored private var shownWord: (word: String, learned: Bool)?
    /// The view's check whose search started last, in any window: there's one spelling panel, whose Change acts on the
    /// main window, so another's late find mustn't take it over.
    private static weak var latest: DocumentSpellingCheck?

    isolated deinit {
        task?.cancel()
    }

    /// Whether the word the panel shows was learned or unlearned since last asked: its Learn tells no view, which then
    /// check what they show again as for one learned in a context menu.
    func panelLearnedWord() -> Bool {
        guard let shownWord else {
            return false
        }
        let learned = isLearned(shownWord.word)
        self.shownWord = (shownWord.word, learned)
        return learned != shownWord.learned
    }

    /// Starts `search` from `offset`, in place of any under way in any view: what it finds is selected (`select`) and shown in the
    /// panel, which shows nothing when there's nothing left. Once `moved` says the selection did (a click, a key typed),
    /// or the text changes, the person has gone on, and a long search's late find would take the selection from them or
    /// select the wrong text: it stops, having found nothing.
    func start(_ search: SpellingSearch, from offset: Int, moved: @escaping () -> Bool, select: @escaping (NSRange) -> Void) {
        if let latest = Self.latest, latest !== self {
            latest.cancel()
        }
        Self.latest = self
        task?.cancel()
        var search = search
        search.chunkLength = chunkLength ?? search.chunkLength
        search.isWanted = { !moved() }
        search.afterEachCheck = afterEachCheck
        task = Task { [weak self] in
            let outcome = await search.next(from: offset)
            guard let self, !Task.isCancelled else {
                return
            }
            task = nil
            switch outcome {
            case .stale:
                break
            case .nothing:
                shownWord = nil
                panel.showWord("")
            case .found(let found):
                select(found.range)
                show(found)
            }
        }
    }

    /// Stops the search under way, as its view leaves its window.
    func cancel() {
        task?.cancel()
        task = nil
    }

    private func show(_ found: SpellingSearch.Found) {
        guard let grammar = found.grammar else {
            shownWord = (found.word, isLearned(found.word))
            panel.showWord(found.word)
            return
        }
        shownWord = nil
        var detail: [String: Any] = [NSGrammarRange: NSValue(range: grammar.phrase.range)]
        detail[NSGrammarUserDescription] = grammar.phrase.description
        detail[NSGrammarCorrections] = grammar.phrase.corrections
        panel.showGrammar(grammar.sentence, detail)
    }
}

/// The spelling panel, as a search shows what it found: AppKit's, or a test's stand-in.
struct SpellingPanel {
    var show: () -> Void = { NSSpellChecker.shared.spellingPanel.orderFront(nil) }
    var showWord: (String) -> Void = { NSSpellChecker.shared.updateSpellingPanel(withMisspelledWord: $0) }
    var showGrammar: (String, [String: Any]) -> Void = {
        NSSpellChecker.shared.updateSpellingPanel(withGrammarString: $0, detail: $1)
    }
}
