import AppKit
import MarkneatEditorCore

/// Where an editor has its window's keyboard: in its text, or in its find bar. The app's Format and Insert commands go
/// down the responder chain, so they act only from an editor's text, and Find only from an editor's text or find bar;
/// elsewhere (the sidebar, a link's card) they'd do nothing, and their shortcuts belong to whatever has the keyboard.
public enum EditorKeyboard: Equatable, Sendable {
    case text
    case findBar
}

extension EditorController {
    /// The list view the controller's file shows in, when one does.
    var listView: BlockListView? {
        engine?.host as? BlockListView
    }

    /// What takes the keyboard back in place of `responder`, which had it before something over the view held it (Quick
    /// Open). A block's view pooled since (a reload, a scroll) may show another block now, where typing would land: the
    /// block it showed takes the keyboard again where that block still is (`BlockListEngine.restoreKeptPlace()`, which
    /// gives it the keyboard), or else the view, with no caret, as after a reload. A front matter header's input gone
    /// since (a new tag's or field's goes as it loses the keyboard), or hidden with its header scrolled away, gives it
    /// to the view too.
    public func keyboardReturn(for responder: NSView) -> NSView {
        if let view = listView, responder is FrontMatterInputField, responder.window == nil || responder.isHiddenOrHasHiddenAncestor {
            return view.canvas
        }
        guard let view = listView, let block = responder as? TextBlockView, block.list === view, view.engine.keyboardBlock !== block else {
            return responder
        }
        if view.engine.restoreKeptPlace(), let caret = view.window?.firstResponder as? NSView {
            return caret
        }
        return view.canvas
    }

    /// Where the rendered view has the keyboard, or `nil` when something else has it, a link's card over the view
    /// included: the canvas and the block views are its text.
    public var keyboard: EditorKeyboard? {
        guard let listView, let responder = listView.window?.firstResponder else {
            return nil
        }
        if responder === listView.canvas || (responder as? TextBlockView)?.list === listView {
            return .text
        }
        return EditorKeyboard.inFindBar(responder, of: listView)
    }
}

extension SourceEditorController {
    /// Where source mode has the keyboard, or `nil` when something else has it.
    public var keyboard: EditorKeyboard? {
        guard let textView, let responder = textView.window?.firstResponder else {
            return nil
        }
        if responder === textView {
            return .text
        }
        return textView.enclosingScrollView.flatMap { EditorKeyboard.inFindBar(responder, of: $0) }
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
