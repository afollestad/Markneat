import AppKit
import MarkneatKit

/// Front matter values over many lines.
extension BlockListView {
    /// Shows the header afresh when `field`, else the input editing, changes size as it wraps, then keeps its selection's
    /// `followedLocation` in view. Not from the field's frame: SwiftUI resizes it in the header as its text changes,
    /// without the header being measured again.
    func fitFrontMatterInput(_ field: FrontMatterInputField? = nil) {
        guard let header = frontMatterHeader, let field = field ?? header.host.editingField, let input = field.input, input.wraps else {
            return
        }
        let size = field.wrappedSize
        let resized = header.inputFit.map { fit in
            fit.input != input || abs(fit.size.width - size.width) > 0.5 || abs(fit.size.height - size.height) > 0.5
        }
        if resized ?? true {
            header.inputFit = (input, size)
            measureFrontMatterHeaderAgain(header)
        }
        // The field editor scrolls only within the field, never the document: the document follows its selection.
        if let editor = field.currentEditor() as? NSTextView, let location = field.followedLocation,
           let caret = Self.caret(in: editor, at: location) {
            header.host.layoutSubtreeIfNeeded()
            header.host.scrollToVisible(header.host.convert(caret, from: editor))
        }
    }

    /// From the field editor's layout: `firstRect(forCharacterRange:actualRange:)` gives only what shows of it. Not
    /// through `layoutManager`, which would turn the window's shared TextKit 2 field editor into TextKit 1.
    private static func caret(in editor: NSTextView, at location: Int) -> NSRect? {
        guard let layout = editor.textLayoutManager, let content = layout.textContentManager,
              let place = content.location(content.documentRange.location, offsetBy: min(location, (editor.string as NSString).length)) else {
            return nil
        }
        var caret: NSRect?
        layout.enumerateTextSegments(in: NSTextRange(location: place), type: .standard, options: .rangeNotRequired) { _, frame, _, _ in
            caret = frame
            return false
        }
        let origin = editor.textContainerOrigin
        return caret.map { $0.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -1, dy: 0) }
    }

    /// Not now, while the field editor's text may be processing an edit: resizing the field would lay that text out
    /// mid-edit.
    func fitFrontMatterInputSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.fitFrontMatterInput()
        }
    }

    /// Has the value's input show the field's value and the header measured with it: measured with what was typed, line
    /// breaks the document dropped would leave it taller. One the keyboard came back to keeps what's typed.
    func showFrontMatterValue(_ id: FrontMatterFields.FieldID) {
        guard let header = frontMatterHeader, let field = header.host.field(for: .value(id)), field.currentEditor() == nil,
              let row = header.host.content.rows.first(where: { $0.id == id }) else {
            return
        }
        field.stringValue = row.value
        measureFrontMatterHeaderAgain(header)
    }

    private func measureFrontMatterHeaderAgain(_ header: FrontMatterHeaderSession) {
        header.inputResizes += 1
        refreshFrontMatterHeader()
    }

    /// What `input` holds as the document takes it: a paste can bring line breaks into a name or a tag, and a value still
    /// exactly `value`, the file's, keeps its text as written.
    static func entered(_ text: String, in input: FrontMatterInput, holding value: String? = nil) -> String {
        guard input.wraps else {
            return text.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if let value, text == value || lines.joined(separator: "\n") == value {
            return value
        }
        while lines.last?.isEmpty == true {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }
}
