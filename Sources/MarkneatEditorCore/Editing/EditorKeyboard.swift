/// Where an editor has its window's keyboard: in its text, or in its find bar. The app's Format and Insert commands go
/// down the responder chain, so they act only from an editor's text, and Find only from an editor's text or find bar;
/// elsewhere (the sidebar, a link's card) they'd do nothing, and their shortcuts belong to whatever has the keyboard.
public enum EditorKeyboard: Equatable, Sendable {
    case text
    case findBar
}

extension EditorController {
    /// Where the rendered view has the keyboard, or `nil` when something else has it, a link's card over the view
    /// included.
    public var keyboard: EditorKeyboard? {
        engine?.host.keyboard
    }

    /// What takes the keyboard back in place of `view`, which had it before something over the rendered view held it
    /// (Quick Open).
    public func keyboardReturn(for view: PlatformView) -> PlatformView {
        engine?.host.keyboardReturn(for: view) ?? view
    }
}

extension SourceEditorController {
    /// Where source mode has the keyboard, or `nil` when something else has it.
    public var keyboard: EditorKeyboard? {
        host?.keyboard
    }
}
