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
    /// The pill a new tag is typed in shows after the tags, and the row a new field is named in after the rows.
    var addsTag = false
    var addsField = false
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
    var removeTag: (String) -> Void = { _ in }
    var removeField: (FrontMatterFields.FieldID) -> Void = { _ in }
    var inputTookKeyboard: () -> Void = {}
    var inputChanged: (FrontMatterInput, String) -> Void = { _, _ in }
    var inputEnded: (FrontMatterInput, String, FrontMatterInputEnd) -> Void = { _, _, _ in }
}

/// Front matter as the rendered view shows it, over its block's slot (`BlockListView+FrontMatter.swift`): its
/// background stays clear, so the canvas's selection and find highlights show through.
struct FrontMatterHeader: View {
    let content: FrontMatterHeaderContent
    let actions: FrontMatterHeaderActions
    @State private var hoveredRow: FrontMatterFields.FieldID?

    private var size: CGFloat {
        content.theme.pointsPerEm
    }

    private var detailFont: NSFont {
        content.theme.bodyFont.withSize((size * EditorMetrics.frontMatterDetailScale).rounded())
    }

    var body: some View {
        let rowGap = (size * EditorMetrics.frontMatterRowGap).rounded()
        VStack(alignment: .leading, spacing: rowGap) {
            if !content.tags.isEmpty || content.addsTag {
                tags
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
                            // Across the row, so it leaves the names' column as wide as the names.
                            input(.newField, text: "", placeholder: "Name", label: "New field name")
                                .gridCellColumns(2)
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
                TagPill(theme: content.theme, font: detailFont) {
                    Text(tag)
                        .lineLimit(1)
                    if content.isEditable {
                        removeButton(help: "Remove this tag", label: "Remove tag \(tag)") {
                            actions.removeTag(tag)
                        }
                    }
                }
            }
            if content.addsTag {
                TagPill(theme: content.theme, font: detailFont) {
                    input(.newTag, text: "", placeholder: "Tag", label: "New tag", width: (size * EditorMetrics.frontMatterNewTagWidth).rounded())
                }
            } else if content.isEditable {
                Button(action: actions.addTag) {
                    // A pill's height, so it centers on the pills beside it.
                    TagPill(theme: content.theme, font: detailFont, filled: false) {
                        Image(systemName: "plus")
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
        let hovered = hoveredRow == row.id
        let hover = { (inside: Bool) in
            if inside {
                hoveredRow = row.id
            } else if hoveredRow == row.id {
                hoveredRow = nil
            }
        }
        GridRow {
            Text(row.id.key)
                .foregroundStyle(.secondary)
                .onHover(perform: hover)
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
                    input(.value(row.id), text: row.value, placeholder: "", label: row.id.key)
                }
            }
            .onHover(perform: hover)
            if content.isEditable {
                removeButton(help: "Remove this field", label: "Remove field \(row.id.key)") {
                    actions.removeField(row.id)
                }
                .opacity(hovered ? 1 : 0)
                .onHover(perform: hover)
            }
        }
    }

    private var buttons: some View {
        HStack(spacing: (size * EditorMetrics.frontMatterColumnGap).rounded()) {
            Button("Add Field", action: actions.addField)
                .help(Text("Add a field to the front matter"))
            if content.tags.isEmpty, !content.addsTag {
                Button("Add Tag", action: actions.addTag)
                    .help(Text("Add a tag"))
            }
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

    private func input(_ input: FrontMatterInput, text: String, placeholder: String, label: String, width: CGFloat? = nil) -> some View {
        FrontMatterTextField(
            input: input,
            text: text,
            placeholder: placeholder,
            label: label,
            font: input == .newTag ? detailFont : content.theme.bodyFont,
            width: width,
            onKeyboard: actions.inputTookKeyboard,
            onChange: actions.inputChanged,
            onEnd: actions.inputEnded
        )
    }
}

private struct TagPill<Label: View>: View {
    let theme: EditorTheme
    let font: NSFont
    var filled = true
    @ViewBuilder let label: Label

    var body: some View {
        let size = theme.pointsPerEm
        let inset = EditorMetrics.frontMatterTagInset
        HStack(spacing: (size * inset.height).rounded()) {
            label
        }
        .font(Font(font))
        .padding(.horizontal, (size * inset.width).rounded())
        .padding(.vertical, (size * inset.height).rounded())
        .background(Capsule().fill(Color(nsColor: theme.accent).opacity(filled ? 0.16 : 0)))
    }
}
