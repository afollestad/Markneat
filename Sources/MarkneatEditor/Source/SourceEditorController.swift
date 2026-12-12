import AppKit
import MarkneatEditorCore
import MarkneatKit

/// The app's handle on a source-mode editor: it loads text, reads back what was typed, and moves focus, whether or not
/// the view is on screen yet. Text loaded before the view mounts waits here.
@MainActor
public final class SourceEditorController {
    /// Called after each change the person makes; read the text with `currentText()` when it's needed.
    public var onTextChange: (() -> Void)?
    /// Called as an input method's composition opens (`true`) and closes (`false`): from inside the input method's
    /// call, an edit command, the app's own commit or load, the keyboard leaving, or SwiftUI's update as the view goes,
    /// so whatever waited for the composition is taken up later. Marked text is no change (`onTextChange`) until it's
    /// committed; while it's open, `currentText()` holds text the person hasn't chosen, and lacks what the composition
    /// began over (a selection).
    public var onComposingChange: ((Bool) -> Void)?
    /// Called when the context menu (Spelling and Grammar) turns spell or grammar checking on or off in this editor.
    public var onSpellingChange: ((Bool) -> Void)?
    public var onGrammarChange: ((Bool) -> Void)?
    /// Asks the person for image files to insert (Insert ▸ Image…), or none when they cancel.
    public var chooseImages: (() async -> [URL])?
    /// Told as images inserted start coming in, which the app shows once they take a while.
    public var onImportingImages: ((ImageImportProgress) -> Void)?
    /// What takes images brought into the file into its share, when another person shares it with this account
    /// (`AssetClaim`), asked as each batch's turn comes.
    public var assetClaim: (() -> (any AssetClaim)?)?
    /// The Format and Insert items the view's context menu leads with, made afresh for each menu: the app's, so their
    /// titles and key equivalents are the menu bar's.
    public var contextMenuItems: (() -> [NSMenuItem])?
    /// The words Ignore Spelling ignored in the file, which the view checks by and adds to (`SourceTextView`): the
    /// rendered view's too, when the app hands both controllers the same.
    public var ignoredWords = IgnoredWords() {
        didSet {
            textView?.takeIgnoredWords()
        }
    }

    /// The view on screen. A new one takes over the old one's text: SwiftUI can make a replacement before it dismantles
    /// the view it replaces (`detach(_:)` covers the other order). A view that goes while composing (its window closing)
    /// lands its composition first, as the keyboard leaving does: AppKit leaves it marked there, where nothing would
    /// commit it, and the app commits the text only after the view has gone.
    weak var textView: SourceTextView? {
        didSet {
            if let oldValue, oldValue !== textView {
                oldValue.commitComposition()
                if pendingText == nil {
                    pendingText = oldValue.string
                }
            }
            textView?.controller = self
            applyPendingLoad()
        }
    }
    private var pendingText: String?
    private var pendingFocus = false
    /// Focus asked for only if nothing else has the keyboard once the view is on screen.
    private var pendingFocusIfFree = false
    private var pendingSelection: NSRange?
    /// A selection made before the view was in its window, whose scroll into view did nothing there.
    private var scrollsToSelectionOnScreen = false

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

    /// Commits an input method's composition into the text, as the rendered view's `finishComposition()` does, so a
    /// commit of the text (a mode switch, file switch, flush, or quit) takes it: marked text is no change the app hears
    /// of (`onTextChange`) until it's committed. Only where the text must land now: a pause in typing waits for it.
    public func finishComposition() {
        if let textView {
            textView.commitComposition()
        }
    }

    /// Takes the keyboard from the editor, landing a composition, as it's about to go (⌘/): a key handled before SwiftUI
    /// removes the view would be typed or composed there, and its commit land after the rendered view's first edits,
    /// replacing them.
    public func releaseKeyboard() {
        guard let textView, let window = textView.window, window.firstResponder === textView else {
            return
        }
        window.makeFirstResponder(nil)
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

    private func applyPendingLoad(lookingAgain: Bool = true) {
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
            scrollsToSelectionOnScreen = textView.window == nil
        }
        if pendingFocus, let window = textView.window {
            pendingFocus = false
            window.makeFirstResponder(textView)
        }
        if pendingFocusIfFree, let window = textView.window {
            if window.firstResponder == nil || window.firstResponder === window {
                pendingFocusIfFree = false
                window.makeFirstResponder(textView)
            } else if lookingAgain {
                // What has the keyboard may be on its way out: SwiftUI adds this view before it removes the one it
                // replaces, whose find bar or link card field still has it. One more look, once that update is done,
                // tells it from the sidebar or a field that keeps it.
                Task { @MainActor [weak self] in
                    self?.applyPendingLoad(lookingAgain: false)
                }
            } else {
                pendingFocusIfFree = false
            }
        }
    }

    func textViewMovedToWindow() {
        applyPendingLoad()
        guard scrollsToSelectionOnScreen else {
            return
        }
        scrollsToSelectionOnScreen = false
        // Sized as it joins the window: a selection deep in the file (⌘/ from the rendered view's caret) would otherwise
        // show the file's top.
        if let textView {
            textView.scrollRangeToVisible(textView.selectedRange())
        }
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
