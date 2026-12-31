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
    /// As `EditorController.onVoiceOverRead`.
    public var onVoiceOverRead: (() -> Void)?
    /// Called when the context menu (Spelling and Grammar) turns spell or grammar checking on or off in this editor.
    public var onSpellingChange: ((Bool) -> Void)?
    public var onGrammarChange: ((Bool) -> Void)?
    /// Asks the person for image files to insert (Insert ▸ Image…), or none when they cancel.
    public var chooseImages: (() async -> ChosenImages)?
    /// Opens the canvas (Insert ▸ Sketch…) `width` points wide, on `editing` or a new sketch, giving back what the
    /// person drew, or `nil` when they cancel or change nothing.
    public var drawSketch: ((_ editing: SketchFile?, _ width: CGFloat) async -> SketchFile?)?
    /// Runs from the canvas opening until its sketch is in, or isn't.
    package var sketching: Task<Void, Never>?
    /// As `EditorController.imageImport`.
    package var imageImport: Task<Bool, Never>?
    /// How many inserts of images or a sketch were asked for and aren't in yet, each to go in at the caret.
    package var insertsUnderWay = 0
    /// Told as images inserted start coming in, which the app shows once they take a while.
    public var onImportingImages: ((ImageImportProgress) -> Void)?
    /// As `EditorController.onImagesRefused`.
    public var onImagesRefused: ((Int) -> Void)?
    /// What takes images brought into the file into its share, when another person shares it with this account
    /// (`AssetClaim`), asked as each batch's turn comes.
    public var assetClaim: (() -> (any AssetClaim)?)?
    /// What a locked file is sealed with, as images brought into it are; asked as `assetClaim` is.
    public var noteKey: (() -> NoteKey?)?
    /// The Format and Insert items the view's context menu leads with, made afresh for each menu: the app's, so their
    /// titles and key equivalents are the menu bar's.
    public var contextMenuItems: (() -> [PlatformMenuItem])?
    /// The words Ignore Spelling ignored in the file, which the view checks by and adds to (`SourceTextView`): the
    /// rendered view's too, when the app hands both controllers the same.
    public var ignoredWords = IgnoredWords() {
        didSet {
            host?.takeIgnoredWords()
        }
    }

    /// The view on screen. A new one takes over the old one's text and place: SwiftUI can make a replacement before it dismantles
    /// the view it replaces (`detach(_:)` covers the other order). A view that goes while composing (its window closing)
    /// lands its composition first, as the keyboard leaving does: AppKit leaves it marked there, where nothing would
    /// commit it, and the app commits the text only after the view has gone.
    package weak var host: (any SourceTextHosting)? {
        didSet {
            if let host, oldValue !== host, keyboardDeparture.isRecent {
                handKeyboard(to: host)
            }
            if let oldValue, oldValue !== host {
                oldValue.commitComposition()
                handOver(from: oldValue)
                if host != nil {
                    replaced.append(Replaced(view: oldValue))
                }
            }
            host?.controller = self
            applyPendingLoad()
        }
    }
    /// `host` while it shows the file: one reused for another file stays `host`, with that file's controller.
    package var shownHost: (any SourceTextHosting)? {
        host.flatMap { $0.controller === self ? $0 : nil }
    }
    private struct Replaced {
        weak var view: (any SourceTextHosting)?
    }
    /// The views `host` was before, oldest first, until they're dismantled: SwiftUI, making two as it animates a change of
    /// size class, can keep either.
    private var replaced: [Replaced] = []
    private let keyboardDeparture = KeyboardDeparture()
    private var pendingText: String?
    private var pendingFocus = false
    /// Focus asked for only if nothing else has the keyboard once the view is on screen.
    private var pendingFocusIfFree = false
    private var pendingSelection: NSRange?
    /// A selection made before the view was in its window, whose scroll into view did nothing there.
    private var scrollsToSelectionOnScreen = false
    /// Where the person is in the text: the selection, and the characters on screen, which may be far from it.
    private typealias Place = (selection: NSRange, shown: NSRange?)
    /// Where the last view was as it went.
    private var lastPlace: Place?
    /// Where the next text loaded shows, once `letGo()` dropped the one there.
    private var keptPlace: Place?
    /// The characters to scroll to with `pendingSelection`, in place of it, then once the view is in its window.
    private var pendingShown: NSRange?

    public init() {}

    /// The text in the editor now.
    public func currentText() -> String {
        if let host {
            return host.string
        }
        return pendingText ?? ""
    }

    /// Whether an input method is composing in the editor: its marked text is in `currentText()` but not chosen yet.
    public var isComposing: Bool {
        host?.isComposing ?? false
    }

    /// Commits an input method's composition into the text, as the rendered view's `finishComposition()` does, so a
    /// commit of the text (a mode switch, file switch, flush, or quit) takes it: marked text is no change the app hears
    /// of (`onTextChange`) until it's committed. Only where the text must land now: a pause in typing waits for it.
    public func finishComposition() {
        host?.commitComposition()
    }

    /// Takes the keyboard from the editor, landing a composition, as it's about to go (⌘/): a key handled before SwiftUI
    /// removes the view would be typed or composed there, and its commit land after the rendered view's first edits,
    /// replacing them.
    public func releaseKeyboard() {
        guard let host, host.hasKeyboard else {
            return
        }
        host.resignKeyboard()
    }

    /// Replaces the text wholesale, as when a file opens or reloads: undo forgets everything before, and the caret goes to
    /// the start; after `letGo()`, back where it was; or, for an insert under way, on with the text around it.
    public func load(_ text: String) {
        if let keptPlace {
            (pendingSelection, pendingShown) = keptPlace
            self.keptPlace = nil
        } else if insertsUnderWay > 0, let selection = pendingSelection ?? host?.sourceSelection {
            (pendingSelection, pendingShown) = (CarriedRange.carry(selection, fromFile: currentText(), to: text), nil)
        }
        pendingText = text
        applyPendingLoad()
    }

    /// Drops the text, as when a note locks; the next loaded shows where this one did.
    public func letGo() {
        if let host, !host.string.isEmpty {
            lastPlace = Self.place(in: host)
        }
        // Not yet for the empty text.
        keptPlace = nil
        load("")
        keptPlace = lastPlace
    }

    private static func place(in host: any SourceTextHosting) -> Place {
        (host.sourceSelection, host.shownCharacters())
    }

    /// The caret's location, in UTF-16 units: where it is, or where it will go once the view is on screen.
    public func selectedLocation() -> Int {
        pendingSelection?.location ?? host?.sourceSelection.location ?? 0
    }

    /// Moves the caret to `location`, in UTF-16 units, or selects `length` units from there, scrolling it into view, now
    /// or once the view is on screen and its text loaded.
    public func select(_ location: Int, length: Int = 0) {
        pendingSelection = NSRange(location: location, length: length)
        pendingShown = nil
        applyPendingLoad()
    }

    /// Makes the editor first responder, now or once it's on screen.
    public func focus() {
        pendingFocus = true
        applyPendingLoad()
    }

    /// Insert ▸ `command`, from outside the view, the keyboard going to it; false, doing nothing, with no view or where
    /// the command can't act.
    public func insert(_ command: InsertCommand) -> Bool {
        guard let host, host.canRun(.insert(command)) else {
            return false
        }
        focus()
        host.run(.insert(command))
        return true
    }

    /// Makes the editor first responder, now or once it's on screen, unless something else has the keyboard by then.
    public func focusIfFree() {
        pendingFocusIfFree = true
        applyPendingLoad()
    }

    private func applyPendingLoad(lookingAgain: Bool = true) {
        guard let host else {
            return
        }
        if let text = pendingText {
            pendingText = nil
            host.replaceAll(with: text)
        }
        if let selection = pendingSelection {
            pendingSelection = nil
            let range = Self.clamp(selection, to: host)
            host.selectSource(range)
            scroll(host, to: range)
            scrollsToSelectionOnScreen = !host.isInWindow
            if host.isInWindow {
                pendingShown = nil
            }
        }
        if pendingFocus, host.isInWindow {
            pendingFocus = false
            host.takeKeyboard()
        }
        if pendingFocusIfFree, host.isInWindow {
            if host.keyboardIsFree {
                pendingFocusIfFree = false
                host.takeKeyboard()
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

    package func textViewMovedToWindow() {
        applyPendingLoad()
        guard scrollsToSelectionOnScreen else {
            return
        }
        scrollsToSelectionOnScreen = false
        // Sized as it joins the window: a selection deep in the file (⌘/ from the rendered view's caret) would otherwise
        // show the file's top.
        if let host {
            scroll(host, to: host.sourceSelection)
        }
        pendingShown = nil
    }

    /// To `pendingShown` when there is one, else to `selection`.
    private func scroll(_ host: any SourceTextHosting, to selection: NSRange) {
        guard let pendingShown else {
            host.scrollRangeToVisible(selection)
            return
        }
        // At the top already: the last line of a range from there, shown only in part, would scroll the first away.
        if pendingShown.location > 0 {
            host.scrollBack(to: Self.clamp(pendingShown, to: host))
        }
    }

    private static func clamp(_ range: NSRange, to host: any SourceTextHosting) -> NSRange {
        let length = (host.string as NSString).length
        let location = min(max(range.location, 0), length)
        return NSRange(location: location, length: min(max(range.length, 0), length - location))
    }

    /// Keeps a departing view's text and place for the next one, as when SwiftUI rebuilds the editor; its undo history goes.
    package func detach(_ view: any SourceTextHosting) {
        replaced.removeAll { $0.view == nil || $0.view === view }
        guard host === view else {
            return
        }
        handOver(from: view)
        // One reused for another file has its controller.
        let next = replaced.last { $0.view?.controller === self }?.view
        replaced.removeAll { $0.view === next }
        host = next
        // Taken over from, not left on screen.
        replaced.removeAll { $0.view === view }
    }

    /// The keyboard is leaving `view`, as `EditorController.keyboardLeft(_:)`. Not to be handed on where the view was scrolled
    /// away from the caret: UIKit scrolls a text view taking the keyboard to its caret.
    package func keyboardLeft(_ view: any SourceTextHosting) {
        let caret = NSMaxRange(view.sourceSelection)
        guard let shown = view.shownCharacters(), shown.location <= caret, caret <= NSMaxRange(shown) else {
            return
        }
        keyboardDeparture.note()
        if let host, host !== view {
            handKeyboard(to: host)
        }
    }

    /// On the next turn: SwiftUI, animating a change of size class, can move `next` again in this one, which takes the
    /// keyboard from it.
    private func handKeyboard(to next: any SourceTextHosting) {
        Task { @MainActor [weak self, weak next] in
            if let next, self?.host === next, next.isInWindow, next.keyboardIsFree {
                next.takeKeyboard()
            }
        }
    }

    /// Leaves `view`'s text and place for the next view, but for any already waiting for it.
    private func handOver(from view: any SourceTextHosting) {
        if pendingText == nil {
            pendingText = view.string
        }
        guard !view.string.isEmpty else {
            return
        }
        let place = Self.place(in: view)
        lastPlace = place
        if pendingSelection == nil {
            (pendingSelection, pendingShown) = place
        }
    }
}
