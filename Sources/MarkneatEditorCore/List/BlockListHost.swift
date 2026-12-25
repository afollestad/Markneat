import MarkneatKit
import SwiftUI

/// The list view an app shows `BlockListEngine` in: it owns the scrolling viewport, the canvas the blocks sit on, the
/// pool of block views, and the keyboard, and hears what the engine changed.
package protocol BlockListHost: AnyObject {
    /// What shows, in the canvas's coordinates, and how far the viewport's edges are inset over it (the find bar's height,
    /// while it shows over the top).
    var viewport: CGRect { get }
    var viewportInsets: (top: CGFloat, bottom: CGFloat) { get }
    var canvasHeight: CGFloat { get }
    /// Whether the person drags the scroller's knob, which anchor correction mustn't fight.
    var isTrackingScroller: Bool { get }
    /// Scrolls the viewport's top to `y` and tiles, as a scroll by the person does.
    func scrollViewport(toY top: CGFloat)
    func sizeCanvas(_ size: CGSize)

    /// A view from the pool for a block that scrolls sideways (`hosted`) or wraps, and one going back to it.
    func dequeue(hosted: Bool) -> any BlockTextHosting
    func enqueue(_ view: any BlockTextHosting)
    /// Puts `view` (or its sideways host) on the canvas, showing this list's blocks.
    func attach(_ view: any BlockTextHosting)
    /// Frames the sideways host `view` lives in, its text `contentWidth` wide and scrolled to `scrollX` when given.
    func placeHost(of view: any BlockTextHosting, at frame: CGRect, contentWidth: CGFloat, scrollX: CGFloat?)
    /// Scrolls the sideways host `view` lives in to `offset`, as far as its text goes.
    func scrollHost(of view: any BlockTextHosting, toX offset: CGFloat)

    var keyboardView: (any BlockTextHosting)? { get }
    /// Whether the canvas or a view on it (a block, a field over the blocks) has the keyboard.
    var listHasKeyboard: Bool { get }
    /// Whether the canvas or a block has the keyboard, not a field on or over the blocks.
    var textHasKeyboard: Bool { get }
    /// Whether nothing in the window has the keyboard.
    var keyboardIsFree: Bool { get }
    /// Whether the list is in a window, where it can take the keyboard.
    var isInWindow: Bool { get }
    /// Takes the keyboard from whatever in the window has it.
    func resignKeyboard()
    func giveKeyboard(to view: any BlockTextHosting)
    func giveKeyboardToCanvas()
    /// Where the list has its window's keyboard, or `nil` when something else has it.
    var keyboard: EditorKeyboard? { get }
    /// What takes the keyboard back in place of `view`, which had it before something over the list held it.
    func keyboardReturn(for view: PlatformView) -> PlatformView

    /// Takes an edit to the document (the app's session may refuse it, returning nil), and whether it changes the file.
    var commitHandler: ((_ change: (inout MarkdownDocument) -> Void, _ changesFile: () -> Bool) -> MarkdownDocument?)? { get }
    func didEdit()
    /// Commits an input method's composition, which isn't in the model, before the document is read or shown afresh.
    func commitMarkedText()
    /// The controller showing its file here changed.
    func controllerDidChange()

    func documentWillChange()
    func documentDidChange()
    func listSelectionDidChange()
    /// Draws whatever's selected afresh, from where the blocks are now.
    func updateSelectionOverlay()
    /// What shows selected may have changed without the keyboard in the document's text: the block that last had it was
    /// selected into, or let go of.
    func shownSelectionDidChange()
    func blockSelectionPresenceDidChange(_ present: Bool)
    func editabilityDidChange()
    /// `BlockListEngine.allowsWritingTools` changed.
    func writingToolsDidChange()
    /// The quote bars, list markers, and task boxes to draw beside the mounted blocks.
    func setChrome(_ chrome: [BlockChrome])
    /// The mounted blocks were framed: what's drawn or placed over them follows.
    func didPlaceBlocks(_ geometry: ColumnGeometry)
    /// Moves table row `view`, which has the keyboard, into a sideways host as it is.
    func moveIntoHost(_ view: any BlockTextHosting)

    // Keys.
    /// Tells the person a key did nothing.
    func beep()
    /// Has VoiceOver say `message`.
    func announce(_ message: String)
    func scrollPage(down: Bool)
    func scrollToDocumentEdge(end: Bool)
    /// Runs `work` now, or, while a press in the list is followed, once it ends.
    func runAfterPress(_ work: @escaping () -> Void)

    // What's shown over the blocks.
    /// Floats `content` over the list at its fitting size, for `place(_:at:)` to frame.
    func showOverlay<Content: View>(_ content: Content) -> any ListOverlay
    /// Frames `overlay` at `frame`, in the canvas's coordinates.
    func place(_ overlay: any ListOverlay, at frame: CGRect)
    /// A new front matter header on the canvas, hidden, whose controls do `actions`.
    func makeFrontMatterHeader(actions: FrontMatterHeaderActions) -> any FrontMatterHeaderHosting
    func checkSpelling(of view: any BlockTextHosting)
    /// Shows the outline and handle over the image the pointer is over, or hides them; told the same target again after
    /// each tile, to stay above blocks attached since.
    func showImageTarget(_ target: ImageResizeTarget?)
    /// Shows the size a drag of the image's handle would give it, drawn from its origin, or stops showing it.
    func showImageResizePreview(_ preview: CGRect?)
    /// Shows the handle beside the block under the pointer, or none.
    func showHandle(_ handle: BlockHandle?)
    /// Fades the blocks of `unit` as a handle lifts them, or shows every block as it is again.
    func showDragged(_ unit: MoveUnit?)
    /// Draws the line where dragged blocks would drop, or stops drawing it.
    func showDropIndicator(_ rect: CGRect?)
    /// Where the pointer rests over the canvas, in its coordinates.
    var pointer: CGPoint? { get }
    /// The display's pixels per point, which images load at.
    var displayScale: CGFloat { get }

    /// Where Copy and Paste go.
    var clipboard: any EditorPasteboard { get }
}

/// A SwiftUI view a host floats over the list: the link card, the slash menu.
package protocol ListOverlay: AnyObject {
    var size: CGSize { get }
    /// Whether one of its fields has the keyboard.
    var hasKeyboard: Bool { get }
    /// Gives the keyboard to its first editable text field, or its last.
    func focusField(last: Bool)
    func removeFromSuperview()
}

/// A mounted block's text view: a TextKit 1 view over a storage of its own, reused from the host's pool.
package protocol BlockTextHosting: AnyObject {
    /// Whether the view sits in a host that scrolls it sideways (code, and the rows of a table wider than its block).
    var isHosted: Bool { get }
    /// How wide the text is laid out, padding included.
    var contentWidth: CGFloat { get }
    var firstBaseline: CGFloat { get }
    var frame: CGRect { get set }
    /// The block's frame in the canvas: its sideways host's, when it has one.
    var frameInList: CGRect { get }
    var isEditable: Bool { get }
    var isInline: Bool { get set }
    var awaitsReadBack: Bool { get }
    var tableLook: TableRowLook? { get set }
    var rendered: RenderedBlock? { get }
    var blockStorage: NSTextStorage? { get }
    var string: String { get }
    var textSelection: NSRange { get }
    /// Selects `range` as the text view's own selection would be set, reporting the change to the list
    /// (`shownSelectionDidChange()` while the view is `BlockListEngine.keyboardBlock` without the keyboard): restoring a
    /// kept place relies on it.
    func selectText(_ range: NSRange)
    /// The selection's anchor (`selectionAnchor`), when it's still one of its ends; otherwise its start.
    var anchorLocation: Int { get }
    /// The end of the selection that stays put as Shift-moves extend it, carried on into other blocks from there: where
    /// the caret was when it began, so placing a caret sets it.
    var selectionAnchor: Int? { get set }
    /// Whether `selectionAnchor` was set from outside, which AppKit's text view can't be told: its own Shift-moves move
    /// whichever end of the selection the arrow points at. Set the anchor after `selectText`, which clears this.
    var anchorIsUnknownToView: Bool { get }
    /// How many times the view's characters have changed, typed or shown anew: what's worked out from them holds while
    /// this does (`BlockListEngine+ShownOffsets.swift`).
    var textVersion: Int { get }
    /// Draws the view again without laying its text out first.
    func redrawWithoutLayout()
    /// Notes whether a table row is its table's last, which draws the table's bottom edge and its host's scroller; nil
    /// for a block that's no table row.
    func markLastTableRow(_ isLast: Bool?)
    var isLastTableRow: Bool { get }
    func hasMarkedText() -> Bool
    /// Set while a composition is put back as committed text, an edit of its own.
    var isUnmarking: Bool { get }
    /// Takes typing attributes from the text just before the caret (at the start, just after it).
    func takeTypingAttributesFromText()
    /// Scrolls the list, not only the view, until `range` of the view's text is in view.
    func scrollListToShow(_ range: NSRange)
    /// Puts the caret at `location`, downstream: where a line wraps, at the start of the next line, not the end of the
    /// one before (as ⌘→ may have left the view's affinity). Otherwise as `selectText(_:)`.
    func placeCaret(atLocation location: Int)
    /// Sets the selection, `upstream` showing a caret or the upper end at a wrapped line's end rather than the next line's
    /// start, `startUpstream` the lower end.
    func selectText(_ range: NSRange, upstream: Bool, startUpstream: Bool)
    /// Whether the selection's end at `location` shows at the end of a wrapped line (upstream affinity).
    func selectionEndIsUpstream(at location: Int) -> Bool
    /// `location` moved by `move` within the view's text, as the view moves its own caret.
    func location(_ location: Int, movedBy move: SelectionMove) -> Int
    /// Takes `command` as a key pressed in the view, with the modifiers of the key being handled, so it reaches
    /// `BlockListEngine.perform(_:in:)` as the view's own keys do, and the view's own handling only if the engine declines;
    /// ⇧Return in an inline block becomes `.lineBreak` before either.
    func performKey(_ command: EditorCommand)
    /// Types a line break (U+2028) at the selection through the view's own input, as an undoable edit.
    func insertLineBreak()
    /// Types `text` over the selection through the view's own input, as an undoable edit.
    func typeText(_ text: String)
    /// Text typed at the caret takes `format`, or stops taking it (Format ▸ with nothing selected).
    func toggleTypingStyle(_ format: InlineFormat)
    /// Text typed at the caret doesn't continue `style`, as after the Markdown typed for it converted: the closing
    /// delimiter ended it.
    func stopTyping(_ style: InlineStyle)

    // TextKit 1 geometry, in the view's coordinates unless said otherwise.
    var blockLayoutManager: NSLayoutManager? { get }
    var blockTextContainer: NSTextContainer? { get }
    /// Where the text container's origin sits in the view.
    var textOrigin: CGPoint { get }
    /// The character a caret would go before for a click at `point`.
    func insertionIndex(at point: CGPoint) -> Int
    func canvasRect(fromView rect: CGRect) -> CGRect
    func viewPoint(fromCanvas point: CGPoint) -> CGPoint
    /// The frame in the canvas of the sideways host the view scrolls in, if it has one.
    var sidewaysHostFrame: CGRect? { get }
    func show(_ block: RenderedBlock, width: CGFloat, editable: Bool) -> (height: CGFloat, firstLine: CGFloat)
    func layOut(width: CGFloat) -> (height: CGFloat, firstLine: CGFloat)
    func followTextChecking(editable: Bool)
    /// Shows `range` of the text with `look` over its own colors, or as it is (`nil`), until the text is shown afresh.
    func setAnimationLook(_ look: AnimationLook?, in range: NSRange)
}

extension BlockListHost {
    func hasKeyboard(_ view: any BlockTextHosting) -> Bool {
        keyboardView === view
    }
}

extension BlockTextHosting {
    package func selectText(_ range: NSRange, upstream: Bool) {
        selectText(range, upstream: upstream, startUpstream: false)
    }
}
