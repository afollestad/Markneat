/// Source mode's text view, as `SourceEditorController` and `SourceHighlighter` reach it on either platform.
@MainActor
package protocol SourceTextHosting: AnyObject {
    var controller: SourceEditorController? { get set }
    var string: String { get }
    var sourceStorage: NSTextStorage? { get }
    var sourceSelection: NSRange { get }
    func selectSource(_ range: NSRange)
    func scrollRangeToVisible(_ range: NSRange)
    func replaceAll(with text: String)

    /// Whether an input method's marked text is in the view, not chosen yet. The view shows no other marked text, with
    /// predictions and math results turned off: a pause's commit would wait on one, and a flush write it into the file.
    var isComposing: Bool { get }
    /// Lands a composition as typed, reported as a change.
    func commitComposition()

    var isInWindow: Bool { get }
    var hasKeyboard: Bool { get }
    /// Where source mode has its window's keyboard, or `nil` when something else has it.
    var keyboard: EditorKeyboard? { get }
    /// Whether nothing in the window has the keyboard.
    var keyboardIsFree: Bool { get }
    func takeKeyboard()
    /// Takes the keyboard from the view, leaving it with nothing.
    func resignKeyboard()

    func takeIgnoredWords()
    /// The characters on screen, or `nil` when none show.
    func shownCharacters() -> NSRange?
    /// The highlighter's colors went stale: the lines on screen are colored again before they next draw.
    func colorsChanged()
    /// Takes the spelling and grammar marks off `range`, which isn't prose.
    func unmarkSpelling(in range: NSRange)
}
