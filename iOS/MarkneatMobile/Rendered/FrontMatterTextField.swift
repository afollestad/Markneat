import MarkneatEditorCore
import SwiftUI
import UIKit

/// An input in the header, a UIKit one so the list can give it the keyboard and take Return, Tab and Esc from it: a
/// field for one line, which scrolls sideways, and a text view for a value, which wraps.
struct FrontMatterTextField: View {
    let spec: FrontMatterField
    let actions: FrontMatterHeaderActions
    let onEditing: (Bool) -> Void

    var body: some View {
        let font = spec.font
        let centered = !spec.input.wraps
        Input(spec: spec, actions: actions, onEditing: onEditing)
            // SwiftUI reads no baseline from a `UITextField`, which then sits its Grid row on the row above. A field
            // centers its line; a text view, inset by nothing, starts it at the top.
            .alignmentGuide(.firstTextBaseline) { size in
                (centered ? (size.height - font.lineHeight) / 2 : 0) + font.ascender
            }
    }
}

private struct Input: UIViewRepresentable {
    let spec: FrontMatterField
    let actions: FrontMatterHeaderActions
    let onEditing: (Bool) -> Void

    func makeUIView(context: Context) -> UIView {
        let view: any FrontMatterInputView = spec.input.wraps ? FrontMatterValueView() : FrontMatterLineField()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        updateUIView(view, context: context)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let view = view as? any FrontMatterInputView else {
            return
        }
        view.events.input = spec.input
        view.events.actions = actions
        view.events.onEditing = onEditing
        if view.font != spec.font {
            view.font = spec.font
        }
        view.placeholder = spec.placeholder
        view.accessibilityLabel = spec.label
        let writingTools: UIWritingToolsBehavior = spec.allowsWritingTools ? .default : .none
        if view.writingToolsBehavior != writingTools {
            view.writingToolsBehavior = writingTools
            view.rereadInputTraits()
        }
        // What's typed stays until it ends, as on the Mac (`Sources/MarkneatEditor/FrontMatter/FrontMatterTextField.swift`).
        if case .value = spec.input, !view.isFirstResponder, view.typed != spec.text {
            view.typed = spec.text
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UIView, context: Context) -> CGSize? {
        // No wider than offered: a flow's row is narrower than a long tag.
        let fixed = spec.width.map { min($0, proposal.width ?? $0) }
        let width = fixed ?? proposal.width ?? max(view.intrinsicContentSize.width, 0)
        let height = spec.input.wraps
            ? view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up)
            : view.intrinsicContentSize.height
        return CGSize(width: width, height: height)
    }
}

/// One of the header's inputs, a field or a text view.
protocol FrontMatterInputView: UIView, FrontMatterInputActions {
    var events: FrontMatterInputEvents { get }
    var typed: String { get set }
    var font: UIFont? { get set }
    var placeholder: String? { get set }
    var writingToolsBehavior: UIWritingToolsBehavior { get set }
}

/// What each input takes: the keys `FrontMatterInputEvents.keyCommands` makes, and Undo and Redo, which the header
/// decides (`FrontMatterHeaderUIHost.step(redo:)`).
@objc protocol FrontMatterInputActions {
    func pressedFrontMatterKey(_ command: UIKeyCommand)
    func undo(_ sender: Any?)
    func redo(_ sender: Any?)
}

extension FrontMatterInputView {
    /// Undo and Redo come here, or go nowhere while the header refuses them: passed on, the document's would take them.
    func target(forStep action: Selector, else other: () -> Any?) -> Any? {
        switch action {
        case #selector(FrontMatterInputActions.undo(_:)), #selector(FrontMatterInputActions.redo(_:)):
            let redo = action == #selector(FrontMatterInputActions.redo(_:))
            return FrontMatterHeaderUIHost.header(of: self)?.canStep(redo: redo) == true ? self : nil
        default:
            return other()
        }
    }
}

/// What an input tells the header, whichever view it is.
final class FrontMatterInputEvents {
    var input = FrontMatterInput.newTag
    var actions = FrontMatterHeaderActions()
    var onEditing: (Bool) -> Void = { _ in }
    /// Set while a key or an abort ends the editing: the keyboard it moves ends it again, as leaving.
    private var ending = false

    /// Tab, Shift-Tab and Esc, ahead of the focus system's; and in a value, Shift- and Option-Return, which break its line
    /// where Return ends it. None while composing, which an input method's own keys end.
    static func keyCommands(breakingLines: Bool) -> [UIKeyCommand] {
        let action = #selector(FrontMatterInputActions.pressedFrontMatterKey(_:))
        var keys: [(String, UIKeyModifierFlags)] = [("\t", []), ("\t", .shift), (UIKeyCommand.inputEscape, [])]
        if breakingLines {
            keys += [("\r", .shift), ("\r", .alternate)]
        }
        return keys.map { input, flags in
            let command = UIKeyCommand(input: input, modifierFlags: flags, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
    }

    func began() {
        onEditing(true)
        actions.inputTookKeyboard()
    }

    func changed(_ text: String) {
        actions.inputChanged(input, text)
    }

    func selected() {
        actions.inputSelected()
    }

    /// A view's own typing undo outlives its editing: undone once it edits again, it would replay old ranges over the
    /// text the document gave it since.
    func ended(_ view: any FrontMatterInputView) {
        onEditing(false)
        view.undoManager?.removeAllActions()
        if !ending {
            actions.inputEnded(input, view.typed, .left)
        }
    }

    func end(_ text: String, _ end: FrontMatterInputEnd) {
        quietly {
            actions.inputEnded(input, text, end)
        }
    }

    /// Tab, Shift-Tab or Esc (`keyCommands`).
    func pressed(_ command: UIKeyCommand, holding text: String) {
        if command.input == UIKeyCommand.inputEscape {
            end(text, .escaped)
        } else if command.input == "\t" {
            end(text, command.modifierFlags.contains(.shift) ? .backtabbed : .tabbed)
        }
    }

    func quietly(_ work: () -> Void) {
        ending = true
        defer { ending = false }
        work()
    }
}

/// The new tag's input, and the new field's name.
final class FrontMatterLineField: UITextField, UITextFieldDelegate, FrontMatterInputView {
    let events = FrontMatterInputEvents()

    init() {
        super.init(frame: .zero)
        delegate = self
        returnKeyType = .next
        autocapitalizationType = .none
        autocorrectionType = .no
        // Quotes and dashes as typed, as the canvas takes them (`BlockListCanvasUIView.smartQuotesType`).
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        addTarget(self, action: #selector(editingChanged), for: .editingChanged)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    var typed: String {
        get { text ?? "" }
        set { text = newValue }
    }

    /// Until it first lays out text, an empty field sizes by UIKit's default font, not its own: the header, measured
    /// then, came out taller than it lays out. Sized instead as a field in its font holding text.
    override var intrinsicContentSize: CGSize {
        var size = super.intrinsicContentSize
        if let font {
            size.height = Self.height(holding: font)
        }
        return size
    }

    private static var heights: [UIFont: CGFloat] = [:]

    private static func height(holding font: UIFont) -> CGFloat {
        if let height = heights[font] {
            return height
        }
        let sample = UITextField()
        sample.font = font
        sample.text = "X"
        let height = sample.intrinsicContentSize.height
        heights[font] = height
        return height
    }

    override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
        target(forStep: action) { super.target(forAction: action, withSender: sender) }
    }

    func undo(_ sender: Any?) {
        FrontMatterHeaderUIHost.header(of: self)?.step(redo: false)
    }

    func redo(_ sender: Any?) {
        FrontMatterHeaderUIHost.header(of: self)?.step(redo: true)
    }

    override var keyCommands: [UIKeyCommand]? {
        markedTextRange == nil ? FrontMatterInputEvents.keyCommands(breakingLines: false) : nil
    }

    func pressedFrontMatterKey(_ command: UIKeyCommand) {
        events.pressed(command, holding: typed)
    }

    func textFieldDidBeginEditing(_ textField: UITextField) {
        events.began()
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        events.ended(self)
    }

    func textFieldDidChangeSelection(_ textField: UITextField) {
        events.selected()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        events.end(typed, .returned)
        return false
    }

    @objc private func editingChanged() {
        events.changed(typed)
    }
}

/// A field's value, and the new field's: it wraps, and takes line breaks.
final class FrontMatterValueView: UITextView, UITextViewDelegate, FrontMatterInputView {
    let events = FrontMatterInputEvents()
    private let placeholderLabel = UILabel()

    init() {
        super.init(frame: .zero, textContainer: nil)
        delegate = self
        isScrollEnabled = false
        backgroundColor = .clear
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        returnKeyType = .next
        smartQuotesType = .no
        smartDashesType = .no
        smartInsertDeleteType = .no
        placeholderLabel.textColor = .placeholderText
        addSubview(placeholderLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }

    override var font: UIFont? {
        didSet { placeholderLabel.font = font }
    }

    var placeholder: String? {
        get { placeholderLabel.text }
        set { placeholderLabel.text = newValue }
    }

    var typed: String {
        get { text }
        set {
            text = newValue
            placeholderLabel.isHidden = !newValue.isEmpty
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholderLabel.frame = CGRect(x: 0, y: 0, width: bounds.width, height: placeholderLabel.intrinsicContentSize.height)
    }

    override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
        target(forStep: action) { super.target(forAction: action, withSender: sender) }
    }

    func undo(_ sender: Any?) {
        FrontMatterHeaderUIHost.header(of: self)?.step(redo: false)
    }

    func redo(_ sender: Any?) {
        FrontMatterHeaderUIHost.header(of: self)?.step(redo: true)
    }

    override var keyCommands: [UIKeyCommand]? {
        markedTextRange == nil ? FrontMatterInputEvents.keyCommands(breakingLines: true) : nil
    }

    func pressedFrontMatterKey(_ command: UIKeyCommand) {
        // Unlike typing, `insertText` doesn't ask `shouldChangeTextIn`, which would take the break for Return.
        if command.input == "\r" {
            insertText("\n")
        } else {
            events.pressed(command, holding: typed)
        }
    }

    /// Where the caret is, in this view: the selection's end.
    var caretRect: CGRect? {
        selectedTextRange.map { caretRect(for: $0.end) }
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        events.began()
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        events.ended(self)
    }

    func textViewDidChange(_ textView: UITextView) {
        placeholderLabel.isHidden = !text.isEmpty
        events.changed(typed)
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        events.selected()
    }

    /// Return ends the value, from either keyboard; a paste holding line breaks keeps them.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard text == "\n" else {
            return true
        }
        events.end(typed, .returned)
        return false
    }
}
