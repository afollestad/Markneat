import AppKit

/// The app's handle on a source-mode editor: it loads text, reads back what was typed, and moves focus, whether or not
/// the view is on screen yet. Text loaded before the view mounts waits here.
@MainActor
public final class SourceEditorController {
    /// Called after each change the person makes; read the text with `currentText()` when it's needed.
    public var onTextChange: (() -> Void)?
    /// Called when Edit ▸ Spelling and Grammar turns spell or grammar checking on or off in this editor.
    public var onSpellingChange: ((Bool) -> Void)?
    public var onGrammarChange: ((Bool) -> Void)?

    /// The view on screen. A new one takes over the old one's text: SwiftUI can make a replacement before it dismantles
    /// the view it replaces (`detach(_:)` covers the other order).
    weak var textView: SourceTextView? {
        didSet {
            if let oldValue, oldValue !== textView, pendingText == nil {
                pendingText = oldValue.string
            }
            applyPendingLoad()
        }
    }
    private var pendingText: String?
    private var pendingFocus = false
    /// Focus asked for only if nothing else has the keyboard once the view is on screen.
    private var pendingFocusIfFree = false
    private var pendingSelection: NSRange?

    public init() {}

    /// The text in the editor now.
    public func currentText() -> String {
        if let textView {
            return textView.string
        }
        return pendingText ?? ""
    }

    /// Whether an input method is composing in the editor: its marked text is in `currentText()` but not chosen yet.
    /// (The view shows no other marked text: `SourceEditorView` turns off predictions and math results.)
    public var isComposing: Bool {
        textView?.hasMarkedText() ?? false
    }

    /// The text in the editor without an input method's composition, which isn't chosen yet: what a pause in typing
    /// commits, leaving the composition to land once the person chooses.
    public func committedText() -> String {
        guard let textView, textView.hasMarkedText() else {
            return currentText()
        }
        return (textView.string as NSString).replacingCharacters(in: textView.markedRange(), with: "")
    }

    /// Commits an input method's composition into the text, as the rendered view's `finishComposition()` does, so a
    /// commit of the text (a mode switch, file switch, flush, or quit) takes it: marked text is no change the app hears
    /// of, and once the view goes, it's gone. Only where the text must land now: a pause in typing commits around it
    /// (`committedText()`).
    public func finishComposition() {
        guard let textView, textView.hasMarkedText() else {
            return
        }
        textView.unmarkText()
        // The input method lets go of it too, or it would send it again with the next key.
        textView.inputContext?.discardMarkedText()
    }

    /// Replaces the text wholesale, as when a file opens or reloads: the caret goes to the start and undo forgets
    /// everything before.
    public func load(_ text: String) {
        pendingText = text
        applyPendingLoad()
    }

    /// The caret's location, in UTF-16 units: where it is, or where it will go once the view is on screen.
    public func selectedLocation() -> Int {
        pendingSelection?.location ?? textView?.selectedRange().location ?? 0
    }

    /// Moves the caret to `location`, in UTF-16 units, or selects `length` units from there, scrolling it into view, now
    /// or once the view is on screen and its text loaded.
    public func select(_ location: Int, length: Int = 0) {
        pendingSelection = NSRange(location: location, length: length)
        applyPendingLoad()
    }

    /// Makes the editor first responder, now or once it's on screen.
    public func focus() {
        pendingFocus = true
        applyPendingLoad()
    }

    /// Makes the editor first responder, now or once it's on screen, unless something else has the keyboard by then.
    public func focusIfFree() {
        pendingFocusIfFree = true
        applyPendingLoad()
    }

    private func applyPendingLoad() {
        guard let textView else {
            return
        }
        if let text = pendingText {
            pendingText = nil
            textView.replaceAll(with: text)
        }
        if let selection = pendingSelection {
            pendingSelection = nil
            let length = (textView.string as NSString).length
            let location = min(max(selection.location, 0), length)
            let range = NSRange(location: location, length: min(max(selection.length, 0), length - location))
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
        }
        if pendingFocus, let window = textView.window {
            pendingFocus = false
            window.makeFirstResponder(textView)
        }
        if pendingFocusIfFree, let window = textView.window {
            pendingFocusIfFree = false
            if window.firstResponder == nil || window.firstResponder === window {
                window.makeFirstResponder(textView)
            }
        }
    }

    func textViewMovedToWindow() {
        applyPendingLoad()
    }

    /// Keeps a departing view's text for the next one, as when SwiftUI rebuilds the editor; its undo history goes.
    func detach(_ view: SourceTextView) {
        guard textView === view else {
            return
        }
        if pendingText == nil {
            pendingText = view.string
        }
        textView = nil
    }
}
