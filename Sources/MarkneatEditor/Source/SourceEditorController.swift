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

    public init() {}

    /// The text in the editor now.
    public func currentText() -> String {
        if let textView {
            return textView.string
        }
        return pendingText ?? ""
    }

    /// Replaces the text wholesale, as when a file opens or reloads: the caret goes to the start and undo forgets
    /// everything before.
    public func load(_ text: String) {
        pendingText = text
        applyPendingLoad()
    }

    /// Makes the editor first responder, now or once it's on screen.
    public func focus() {
        pendingFocus = true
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
        if pendingFocus, let window = textView.window {
            pendingFocus = false
            window.makeFirstResponder(textView)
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
