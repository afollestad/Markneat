import AppKit

/// Where an editor has its window's keyboard: in its text, or in its find bar. The app's Format and Insert commands go
/// down the responder chain, so they act only from the rendered view's text, and Find only from an editor's text or find
/// bar; elsewhere (the sidebar, a link's card) they'd do nothing, and their shortcuts belong to whatever has the keyboard.
public enum EditorKeyboard: Equatable, Sendable {
    case text
    case findBar
}

extension EditorController {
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
