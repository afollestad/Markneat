import AppKit
import MarkneatEditorCore

/// The spell checker's side of the words a file ignores.
extension IgnoredWords {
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
