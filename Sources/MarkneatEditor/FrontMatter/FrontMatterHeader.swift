import MarkneatEditorCore
import MarkneatKit
import SwiftUI

/// What the front matter header shows: the tags as pills, then every other field as a row of its name and value.
struct FrontMatterHeaderContent: Equatable {
    struct Row: Equatable, Identifiable {
        let id: FrontMatterFields.FieldID
        let value: String
        /// YAML the header shows as written and can't edit (`FrontMatterFields.Value.fixed`).
        let isFixed: Bool
    }

    var tags: [String] = []
    var rows: [Row] = []
    var isEditable = false
    var theme = EditorTheme()
    /// The pill a new tag is typed in shows after the tags, and the row a new field is typed in after the rows.
    var addsTag = false
    var addsField = false
    /// The new tag's input's width (`FrontMatterHeader.newTagWidth(for:theme:)`).
    var newTagWidth: CGFloat = 0
    /// `BlockListView.FrontMatterHeaderSession.inputResizes`.
    var inputResizes = 0
    /// Shown with no front matter yet (`BlockListView.FrontMatterHeaderSession.isPending`): no YAML to edit, and as tall
    /// as the header its input's commit makes, so the text below stays put.
    var isPending = false

    init() {}

    init(pendingWithTheme theme: EditorTheme) {
        isEditable = true
        isPending = true
        self.theme = theme
    }

    init(fields: FrontMatterFields, isEditable: Bool, theme: EditorTheme) {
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
}

/// What the header's controls do (`BlockListView+FrontMatterEdits.swift`).
struct FrontMatterHeaderActions {
    var editYAML: () -> Void = {}
    var addTag: () -> Void = {}
    var addField: () -> Void = {}
    var discardField: () -> Void = {}
    var removeTag: (String) -> Void = { _ in }
    var removeField: (FrontMatterFields.FieldID) -> Void = { _ in }
    var inputTookKeyboard: () -> Void = {}
    var inputChanged: (FrontMatterInput, String) -> Void = { _, _ in }
    var inputSelected: () -> Void = {}
    var inputEnded: (FrontMatterInput, String, FrontMatterInputEnd) -> Void = { _, _, _ in }
}

/// Front matter as the rendered view shows it, over its block's slot (`BlockListView+FrontMatter.swift`): its
/// background stays clear, so the canvas's selection and find highlights show through.
struct FrontMatterHeader: View {
    let content: FrontMatterHeaderContent
    let actions: FrontMatterHeaderActions

    private var size: CGFloat {
        content.theme.pointsPerEm
    }

    private var newFieldWidth: CGFloat {
        (size * EditorMetrics.frontMatterNewFieldWidth).rounded()
    }

    /// What a value keeps clear at its trailing end: room for its input's box, drawn outside the input.
    private var valueInset: CGFloat {
        (size * EditorMetrics.frontMatterInputOutset.width).rounded()
    }

    private var detailFont: NSFont {
        content.theme.bodyFont.withSize((size * EditorMetrics.frontMatterDetailScale).rounded())
    }

    private var tagFont: NSFont {
        Self.tagFont(content.theme)
    }

    /// How wide the new tag's input stands holding `text`: from its least width, as wide as `text` and the caret after it.
    static func newTagWidth(for text: String, theme: EditorTheme) -> CGFloat {
        let least = (theme.pointsPerEm * EditorMetrics.frontMatterNewTagLeastWidth).rounded()
        let typed = (text as NSString).size(withAttributes: [.font: tagFont(theme)]).width
        // The field's cell insets its text by a few points each side.
        return max(least, (typed + 8).rounded(.up))
    }

    private static func tagFont(_ theme: EditorTheme) -> NSFont {
        theme.bodyFont.withSize((theme.pointsPerEm * EditorMetrics.frontMatterTagScale).rounded())
    }

    var body: some View {
        let rowGap = (size * EditorMetrics.frontMatterRowGap).rounded()
        VStack(alignment: .leading, spacing: rowGap) {
            if !content.tags.isEmpty || content.isEditable {
                // Only above rows or buttons: the divider keeps its own gap.
                let below = !content.rows.isEmpty || content.isEditable
                tags
                    .padding(.bottom, below ? (size * EditorMetrics.frontMatterGapBelowTags).rounded() - rowGap : 0)
            }
            if !content.rows.isEmpty || content.addsField {
                Grid(
                    alignment: .leadingFirstTextBaseline,
                    horizontalSpacing: (size * EditorMetrics.frontMatterColumnGap).rounded(),
                    verticalSpacing: rowGap
                ) {
                    ForEach(content.rows) { row in
                        fieldRow(row)
                    }
                    if content.addsField {
                        GridRow {
                            // Fixed, as a flexible input would take the width a Grid probes it with.
                            input(.newField, text: "", placeholder: "Name", label: "New field name", width: newFieldWidth)
                            input(.newFieldValue, text: "", placeholder: "Value", label: "New field value")
                                .padding(.trailing, valueInset)
                            removeButton(help: "Discard this field", label: "Discard new field", action: actions.discardField)
                        }
                    }
                }
            }
            if content.isEditable {
                buttons
            }
            Divider()
                .padding(.top, (size * EditorMetrics.frontMatterDividerGap).rounded() - rowGap)
        }
        .font(Font(content.theme.bodyFont))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Front Matter"))
    }

    private var tags: some View {
        FlowLayout(spacing: (size * EditorMetrics.frontMatterTagGap).rounded()) {
            ForEach(content.tags, id: \.self) { tag in
                TagPill(theme: content.theme, font: tagFont) {
                    Text(tag)
                        .lineLimit(1)
                    if content.isEditable {
                        Button {
                            actions.removeTag(tag)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: (tagFont.pointSize * 0.7).rounded(), weight: .semibold))
                                // AppKit hits a borderless button by its frame, never a wider `contentShape`: pad the
                                // label, and take the padding back outside, to click past the small glyph.
                                .padding((size * EditorMetrics.frontMatterTagSpacing).rounded())
                        }
                        .padding(-(size * EditorMetrics.frontMatterTagSpacing).rounded())
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color(nsColor: content.theme.accent).opacity(0.7))
                        .help(Text("Remove this tag"))
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
            }
            if content.addsTag {
                TagPill(theme: content.theme, font: tagFont) {
                    input(.newTag, text: "", placeholder: "Tag", label: "New tag", width: content.newTagWidth)
                }
            } else if content.isEditable {
                Button(action: actions.addTag) {
                    TagPill(theme: content.theme, font: tagFont, isAdding: true, isRound: !content.tags.isEmpty) {
                        Image(systemName: "plus")
                            .font(.system(size: (tagFont.pointSize * 0.8).rounded(), weight: .medium))
                        if content.tags.isEmpty {
                            Text("Add Tag")
                        }
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help(Text("Add a tag"))
                .accessibilityLabel(Text("Add Tag"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tags"))
    }

    @ViewBuilder
    private func fieldRow(_ row: FrontMatterHeaderContent.Row) -> some View {
        GridRow {
            Text(row.id.key)
                .foregroundStyle(.secondary)
                // As wide as the new field's input, so the values stay put as one opens, and as a name no wider lands.
                .frame(minWidth: newFieldWidth, alignment: .leading)
                .contextMenu {
                    if content.isEditable {
                        Button("Remove Field") {
                            actions.removeField(row.id)
                        }
                    }
                }
                .accessibilityActions {
                    if content.isEditable {
                        Button("Remove Field") {
                            actions.removeField(row.id)
                        }
                    }
                }
            Group {
                if row.isFixed || !content.isEditable {
                    // YAML the header can't edit shows as written, in code's face.
                    Text(row.value)
                        .font(Font(row.isFixed ? content.theme.codeFont : content.theme.bodyFont))
                        .foregroundStyle(row.isFixed ? HierarchicalShapeStyle.secondary : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    input(.value(row.id), text: row.value, placeholder: "Value", label: row.id.key)
                }
            }
            .padding(.trailing, valueInset)
            if content.isEditable {
                removeButton(help: "Remove this field", label: "Remove field \(row.id.key)") {
                    actions.removeField(row.id)
                }
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: (size * EditorMetrics.frontMatterColumnGap).rounded()) {
            Button("Add Field", action: actions.addField)
                .help(Text("Add a field to the front matter"))
            Spacer()
            if !content.isPending {
                Button("Edit YAML", action: actions.editYAML)
                    .help(Text("Show the front matter as YAML to edit it"))
            }
        }
        .buttonStyle(.borderless)
        .font(Font(detailFont))
        .foregroundStyle(.secondary)
    }

    private func removeButton(help: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .imageScale(.small)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(Text(help))
        .accessibilityLabel(Text(label))
    }

    @ViewBuilder
    private func input(_ input: FrontMatterInput, text: String, placeholder: String, label: String, width: CGFloat? = nil) -> some View {
        let field = FrontMatterTextField(
            input: input,
            text: text,
            placeholder: placeholder,
            label: label,
            font: input == .newTag ? tagFont : content.theme.bodyFont,
            width: width,
            onKeyboard: actions.inputTookKeyboard,
            onChange: actions.inputChanged,
            onSelect: actions.inputSelected,
            onEnd: actions.inputEnded
        )
        if input == .newTag {
            // Its pill shows where it is.
            field
        } else {
            FrontMatterInputBox(field: field, theme: content.theme)
        }
    }
}

/// An input in its box while it's empty or edits, so a blank one shows where to type and a filled one reads as the
/// value it holds. A new field's inputs hold nothing of the document, so they stay boxed until it's written.
private struct FrontMatterInputBox: View {
    let field: FrontMatterTextField
    let theme: EditorTheme
    @State private var isEditing = false

    var body: some View {
        let outset = EditorMetrics.frontMatterInputOutset
        let across = (theme.pointsPerEm * outset.width).rounded()
        var field = field
        field.onEditing = { isEditing = $0 }
        return field
            .overlay {
                if isEditing || field.text.isEmpty {
                    RoundedRectangle(cornerRadius: across)
                        .strokeBorder(
                            isEditing ? Color(nsColor: theme.accent) : Color(nsColor: .tertiaryLabelColor).opacity(0.6),
                            lineWidth: isEditing ? 1.5 : 1
                        )
                        .padding(.horizontal, -across)
                        .padding(.vertical, -(theme.pointsPerEm * outset.height).rounded())
                        .allowsHitTesting(false)
                }
            }
    }
}

/// A tag, or the new tag's input, on a wash of the accent; or, `isAdding`, the button that opens that input, outlined.
private struct TagPill<Label: View>: View {
    let theme: EditorTheme
    let font: NSFont
    var isAdding = false
    /// A circle around its label rather than a capsule inset beside it.
    var isRound = false
    @ViewBuilder let label: Label

    var body: some View {
        let size = theme.pointsPerEm
        let height = (size * EditorMetrics.frontMatterTagHeight).rounded()
        let content = HStack(spacing: (size * EditorMetrics.frontMatterTagSpacing).rounded()) {
            label
        }
        .font(Font(font))
        // Centered on its line, lowercase text sits low: lift it to between its caps' and its lowercase's centers.
        .offset(y: -((font.ascender + font.descender) / 2 - (font.capHeight + font.xHeight) / 4).rounded())
        .padding(.horizontal, isRound ? 0 : (size * EditorMetrics.frontMatterTagInset).rounded())
        .frame(width: isRound ? height : nil, height: height)
        if isAdding {
            // `strokeBorder` on a capsule draws flat ends at some widths.
            content.background(
                Capsule()
                    .stroke(Color(nsColor: .tertiaryLabelColor).opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .padding(0.5)
            )
        } else {
            content
                .foregroundStyle(Color(nsColor: theme.accent))
                .background(Capsule().fill(Color(nsColor: theme.accent).opacity(0.12)))
        }
    }
}
