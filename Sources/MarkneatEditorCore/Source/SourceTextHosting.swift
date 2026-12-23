import MarkneatKit

/// Source mode's text view, as `SourceEditorController` and `SourceHighlighter` reach it on either platform.
@MainActor
package protocol SourceTextHosting: AnyObject {
    var controller: SourceEditorController? { get set }
    var highlighter: SourceHighlighter? { get }
    var string: String { get }
    var isEditable: Bool { get }
    /// The file's folder, which images inserted are brought beside (`SourceTextHosting+Images.swift`).
    var imageDirectory: URL? { get }
    /// The images last inserted, which the next wait for (`insertImages(_:)`).
    var imageImport: Task<Bool, Never>? { get set }
    var sourceStorage: NSTextStorage? { get }
    var sourceSelection: NSRange { get }
    /// How wide the text lays out, past its insets and padding; 0 before the view is laid out.
    var sourceTextWidth: CGFloat { get }
    func selectSource(_ range: NSRange)
    func scrollRangeToVisible(_ range: NSRange)
    /// Scrolls to `range`, a view's worth of text, just loaded perhaps.
    func scrollBack(to range: NSRange)
    func replaceAll(with text: String)
    /// Makes `changes` one undo step called `name`, kept apart from the typing around it; false when the view refuses.
    func replace(_ changes: [SourceEdit.Change], named name: String) -> Bool
    func beep()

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
