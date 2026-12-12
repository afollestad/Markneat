import MarkneatKit

/// Front matter values over many lines.
extension BlockListEngine {
    /// Shows the header afresh when `input`, else the input editing, changes size as it wraps, then keeps its selection
    /// in view. Not from the input's frame: SwiftUI resizes it in the header as its text changes, without the header being
    /// measured again.
    package func fitFrontMatterInput(_ input: FrontMatterInput? = nil) {
        guard let header = frontMatterHeader, let input = input ?? header.host.editingInput, input.wraps,
              let size = header.host.wrappedSize(of: input) else {
            return
        }
        let resized = header.inputFit.map { fit in
            fit.input != input || abs(fit.size.width - size.width) > 0.5 || abs(fit.size.height - size.height) > 0.5
        }
        if resized ?? true {
            header.inputFit = (input, size)
            measureFrontMatterHeaderAgain(header)
        }
        header.host.followSelection(in: input)
    }

    /// Not now, while the input's text may be processing an edit: resizing the input would lay that text out mid-edit.
    package func fitFrontMatterInputSoon() {
        DispatchQueue.main.async { [weak self] in
            self?.fitFrontMatterInput()
        }
    }

    /// Has the value's input show the field's value and the header measured with it: measured with what was typed, line
    /// breaks the document dropped would leave it taller. One the keyboard came back to keeps what's typed.
    package func showFrontMatterValue(_ id: FrontMatterFields.FieldID) {
        guard let header = frontMatterHeader, header.host.text(of: .value(id)) != nil, header.host.editingInput != .value(id),
              let row = header.host.content.rows.first(where: { $0.id == id }) else {
            return
        }
        header.host.setText(row.value, of: .value(id))
        measureFrontMatterHeaderAgain(header)
    }

    private func measureFrontMatterHeaderAgain(_ header: FrontMatterHeaderSession) {
        header.inputResizes += 1
        refreshFrontMatterHeader()
    }

    /// What `input` holds as the document takes it: a paste can bring line breaks into a name or a tag, and a value still
    /// exactly `value`, the file's, keeps its text as written.
    package static func entered(_ text: String, in input: FrontMatterInput, holding value: String? = nil) -> String {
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
