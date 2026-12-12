import AppKit
import MarkneatEditorCore

extension BlockListView {
    /// A block's view pooled since (a reload, a scroll) may show another block now, where typing would land: the block it
    /// showed takes the keyboard again where that block still is (`BlockListEngine.restoreKeptPlace()`, which gives it
    /// the keyboard), or else the canvas, with no caret, as after a reload. A front matter header's input gone since (a
    /// new tag's or field's goes as it loses the keyboard), or hidden with its header scrolled away, gives it to the
    /// canvas too.
    package func keyboardReturn(for view: NSView) -> NSView {
        if view is FrontMatterInputField, view.window == nil || view.isHiddenOrHasHiddenAncestor {
            return canvas
        }
        guard let block = view as? TextBlockView, block.list === self, engine.keyboardBlock !== block else {
            return view
        }
        if engine.restoreKeptPlace(), let caret = window?.firstResponder as? NSView {
            return caret
        }
        return canvas
    }

    /// A link's card over the view counts as something else: the canvas and the block views are its text.
    package var keyboard: EditorKeyboard? {
        guard let responder = window?.firstResponder else {
            return nil
        }
        if responder === canvas || (responder as? TextBlockView)?.list === self {
            return .text
        }
        return EditorKeyboard.inFindBar(responder, of: self)
    }
}

extension SourceTextView {
    var keyboard: EditorKeyboard? {
        guard let responder = window?.firstResponder else {
            return nil
        }
        if responder === self {
            return .text
        }
        return enclosingScrollView.flatMap { EditorKeyboard.inFindBar(responder, of: $0) }
    }
}

extension EditorKeyboard {
    /// `.findBar` when `responder` is in `container`'s find bar: its search or replace field, whose field editor the
    /// field holds while it edits.
    fileprivate static func inFindBar(_ responder: NSResponder, of container: NSScrollView) -> EditorKeyboard? {
        guard container.isFindBarVisible, let bar = container.findBarView, (responder as? NSView)?.isDescendant(of: bar) == true else {
            return nil
        }
        return .findBar
    }
}
