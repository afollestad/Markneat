import MarkneatKit

/// What the front matter header shows: the tags as pills, then every other field as a row of its name and value.
package struct FrontMatterHeaderContent: Equatable {
    package struct Row: Equatable, Identifiable {
        package let id: FrontMatterFields.FieldID
        package let value: String
        /// YAML the header shows as written and can't edit (`FrontMatterFields.Value.fixed`).
        package let isFixed: Bool
    }

    package var tags: [String] = []
    package var rows: [Row] = []
    package var isEditable = false
    /// `BlockListEngine.allowsWritingTools`.
    package var allowsWritingTools = true
    package var theme = EditorTheme()
    /// The pill a new tag is typed in shows after the tags, and the row a new field is typed in after the rows.
    package var addsTag = false
    package var addsField = false
    /// The new tag's input's width (`EditorTheme.frontMatterNewTagWidth(for:)`).
    package var newTagWidth: CGFloat = 0
    /// `BlockListEngine.FrontMatterHeaderSession.inputResizes`.
    package var inputResizes = 0
    /// Other notes' tags, picked with a click while the new tag's input shows
    /// (`BlockListEngine.FrontMatterHeaderSession.suggestedTags(excluding:)`).
    package var tagSuggestions: [String] = []
    /// Shown with no front matter yet (`BlockListEngine.FrontMatterHeaderSession.isPending`): no YAML to edit, and as tall
    /// as the header its input's commit makes, so the text below stays put.
    package var isPending = false

    package init() {}

    package init(pendingWithTheme theme: EditorTheme) {
        isEditable = true
        isPending = true
        self.theme = theme
    }

    package init(fields: FrontMatterFields, isEditable: Bool, theme: EditorTheme) {
        let tagField = fields.tagField
        tags = fields.tags
        rows = fields.fields.filter { $0.id != tagField?.id }.map { field in
            switch field.value {
            case .text(let text):
                Row(id: field.id, value: text, isFixed: false)
            case .tags(let tags):
                // A second tags field: only the first is the header's.
                Row(id: field.id, value: tags.joined(separator: ", "), isFixed: true)
            case .fixed(let yaml):
                Row(id: field.id, value: yaml, isFixed: true)
            }
        }
        self.isEditable = isEditable
        self.theme = theme
    }

    /// `inputs` in the order Tab goes through them: the new tag's, the rows' values, then the new field's name and value.
    package func tabOrder(_ inputs: [FrontMatterInput]) -> [FrontMatterInput] {
        inputs.sorted { order(of: $0) < order(of: $1) }
    }

    private func order(of input: FrontMatterInput) -> Int {
        switch input {
        case .newTag:
            -1
        case .value(let id):
            rows.firstIndex { $0.id == id } ?? Int.max - 2
        case .newField:
            Int.max - 1
        case .newFieldValue:
            Int.max
        }
    }
}

/// What the header's controls do (`BlockListEngine+FrontMatterEdits.swift`).
package struct FrontMatterHeaderActions {
    package var editYAML: () -> Void = {}
    package var addTag: () -> Void = {}
    package var pickTag: (String) -> Void = { _ in }
    package var addField: () -> Void = {}
    package var discardField: () -> Void = {}
    package var removeTag: (String) -> Void = { _ in }
    package var removeField: (FrontMatterFields.FieldID) -> Void = { _ in }
    package var inputTookKeyboard: () -> Void = {}
    package var inputChanged: (FrontMatterInput, String) -> Void = { _, _ in }
    package var inputSelected: () -> Void = {}
    package var inputEnded: (FrontMatterInput, String, FrontMatterInputEnd) -> Void = { _, _, _ in }

    package init() {}
}

/// The view showing the front matter header over item 0's slot (`BlockListEngine+FrontMatter.swift`), framed in the
/// canvas, whose inputs are AppKit or UIKit fields.
package protocol FrontMatterHeaderHosting: AnyObject {
    var frame: CGRect { get set }
    var isHidden: Bool { get set }
    var content: FrontMatterHeaderContent { get }
    /// Shows `content` before the header is next measured. Returns whether it changed.
    @discardableResult
    func show(_ content: FrontMatterHeaderContent) -> Bool
    func height(fittingWidth width: CGFloat) -> CGFloat
    /// The inputs in the order Tab goes through them.
    func inputs() -> [FrontMatterInput]
    /// Whether the header, or an input in it, has the keyboard.
    var hasKeyboard: Bool { get }
    /// The input with the keyboard, and what's typed in it so far.
    var editingInput: FrontMatterInput? { get }
    var editingText: String? { get }
    // An input is read, set, or given the keyboard only once the header is laid out: a new row's appears only then.
    /// What `input` holds; nil while it isn't shown.
    func text(of input: FrontMatterInput) -> String?
    func setText(_ text: String, of input: FrontMatterInput)
    /// Returns whether `input` is shown to take it.
    @discardableResult
    func giveKeyboard(to input: FrontMatterInput) -> Bool
    /// Ends the editing input's editing, dropping what's typed.
    func abortEditing()
    /// How large `input` stands holding its text, wrapped.
    func wrappedSize(of input: FrontMatterInput) -> CGSize?
    /// Scrolls the list until the selection in `input`, while it edits, shows: the input scrolls only within itself.
    func followSelection(in input: FrontMatterInput)
}

/// One of the header's inputs: a field's value, the new tag's, or the new field's name and value.
package enum FrontMatterInput: Hashable {
    case value(FrontMatterFields.FieldID)
    case newTag
    case newField
    case newFieldValue

    package var isNewField: Bool {
        self == .newField || self == .newFieldValue
    }

    /// Also takes line breaks.
    package var wraps: Bool {
        switch self {
        case .value, .newFieldValue:
            true
        case .newTag, .newField:
            false
        }
    }
}

/// How an input's editing ended: by Return, Tab, Shift-Tab or Esc, or by the keyboard going elsewhere.
package enum FrontMatterInputEnd {
    case returned
    case tabbed
    case backtabbed
    case escaped
    case left
}

extension EditorTheme {
    package static let frontMatterNewTagPlaceholder = "Tag"

    package var frontMatterTagFont: PlatformFont {
        let scale = Self.sizesForTouch ? EditorMetrics.frontMatterTouchTagScale : EditorMetrics.frontMatterTagScale
        return bodyFont.withSize((pointsPerEm * scale).rounded())
    }

    package var frontMatterTagHeight: CGFloat {
        (pointsPerEm * (Self.sizesForTouch ? EditorMetrics.frontMatterTouchTagHeight : EditorMetrics.frontMatterTagHeight)).rounded()
    }

    /// How wide the new tag's input stands holding `text`: as wide as its placeholder, or as `text` once that's wider, so
    /// its pill hugs it as a saved tag's does.
    package func frontMatterNewTagWidth(for text: String) -> CGFloat {
        let width = { (text: String) in (text as NSString).size(withAttributes: [.font: self.frontMatterTagFont]).width }
        // Room for the caret, and on the Mac for the cell's own insets; UIKit's field insets its text by none.
        let slack: CGFloat = Self.sizesForTouch ? 2 : 8
        return (max(width(Self.frontMatterNewTagPlaceholder), width(text)) + slack).rounded(.up)
    }
}
