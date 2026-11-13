import AppKit

/// A block's Writing Tools are the document's (`WritingToolsSession`), with this block's caret or selection part of the
/// document's; this view's own, over one block, stay off (`writingToolsBehavior`).
extension TextBlockView {
    /// AppKit's own route, which finds the canvas's coordinator up the responder chain; a text view's would start its
    /// own Writing Tools, which are off.
    override func showWritingTools(_ sender: Any?) {
        NSApp.showWritingTools(sender)
    }

}
