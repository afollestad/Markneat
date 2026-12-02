import AppKit

/// The words Ignore Spelling ignored in one open file, which both of its views check by: the rendered view's blocks
/// (`BlockListView+Spelling.swift`) and source mode (`SourceTextView`), so a word ignored in one isn't marked in the
/// other. The app hands one to both of a file's controllers. It starts with the app's own name, which no dictionary
/// knows, and which the Welcome note uses from the first launch.
@MainActor
@Observable
public final class IgnoredWords {
    var words = ["Markneat"]

    public init() {}

    /// Takes up the words `tag`'s spell checker document ignores that aren't here yet, returning whether there were any.
    @discardableResult
    func takeUp(fromSpellDocumentWithTag tag: Int) -> Bool {
        let added = (NSSpellChecker.shared.ignoredWords(inSpellDocumentWithTag: tag) ?? []).filter { !words.contains($0) }
        words += added
        return !added.isEmpty
    }

    /// Gives `tag`'s spell checker document these words, and no others.
    func give(toSpellDocumentWithTag tag: Int) {
        NSSpellChecker.shared.setIgnoredWords(words, inSpellDocumentWithTag: tag)
    }
}
