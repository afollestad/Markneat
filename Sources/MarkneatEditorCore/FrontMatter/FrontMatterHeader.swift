import MarkneatKit
import SwiftUI

/// Front matter as the rendered view shows it, over its block's slot (`BlockListEngine+FrontMatter.swift`): its
/// background stays clear, so the canvas's selection and find highlights show through. Each app makes its inputs
/// (`field`), which its list gives the keyboard, each told whether it edits.
package struct FrontMatterHeader<Field: View>: View {
    let content: FrontMatterHeaderContent
    let actions: FrontMatterHeaderActions
    let field: (FrontMatterField, _ onEditing: @escaping (Bool) -> Void) -> Field

    package init(
        content: FrontMatterHeaderContent,
        actions: FrontMatterHeaderActions,
        field: @escaping (FrontMatterField, _ onEditing: @escaping (Bool) -> Void) -> Field
    ) {
        self.content = content
        self.actions = actions
        self.field = field
    }

    private var size: CGFloat {
        content.theme.pointsPerEm
    }

    private var newFieldWidth: CGFloat {
        (size * EditorMetrics.frontMatterNewFieldWidth).rounded()
    }

    /// How far an input's text sits in from its box's sides; an editable header's text shown without one sits in as far,
    /// so it stays put as the box comes and goes. A read-only header's never boxes, so its text lines up with the pills.
    private var inputInset: CGFloat {
        content.isEditable ? (size * EditorMetrics.frontMatterInputOutset.width).rounded() : 0
    }

    private var detailFont: PlatformFont {
        content.theme.bodyFont.withSize((size * EditorMetrics.frontMatterDetailScale).rounded())
    }

    private var tagFont: PlatformFont {
        content.theme.frontMatterTagFont
    }

    package var body: some View {
        let rowGap = (size * EditorMetrics.frontMatterRowGap).rounded()
        // A note with only tags shows no properties' row: the tags' menu holds Add Property.
        let hasRows = !content.rows.isEmpty || content.addsField
        VStack(alignment: .leading, spacing: rowGap) {
            if !content.tags.isEmpty || content.isEditable {
                // Only above rows: the divider keeps its own gap.
                tags
                    .padding(.bottom, hasRows ? (size * EditorMetrics.frontMatterGapBelowTags).rounded() - rowGap : 0)
            }
            if hasRows {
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
                            input(.newField, text: "", placeholder: "Name", label: "New property name", width: newFieldWidth)
                            input(.newFieldValue, text: "", placeholder: "Value", label: "New property value")
                            removeButton(help: "Discard this property", label: "Discard new property", action: actions.discardField)
                        }
                    }
                }
            }
            if content.isEditable && hasRows {
                addPropertyButton
                    .padding(.top, (size * EditorMetrics.frontMatterGapAboveButtons).rounded() - rowGap)
            }
            Divider()
                .padding(.top, (size * EditorMetrics.frontMatterDividerGap).rounded() - rowGap)
        }
        .font(Font(content.theme.bodyFont))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tags and Properties"))
    }

    private var tagGap: CGFloat {
        (size * EditorMetrics.frontMatterTagGap).rounded()
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: tagGap) {
            noteTags
            if content.addsTag && !content.tagSuggestions.isEmpty {
                suggestions
            }
        }
    }

    private var noteTags: some View {
        FlowLayout(spacing: tagGap) {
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
                        .foregroundStyle(Color(platform: content.theme.accent).opacity(0.7))
                        .tooltipOnly("Remove this tag")
                        .accessibilityLabel(Text("Remove tag \(tag)"))
                    }
                }
            }
            if content.addsTag {
                TagPill(theme: content.theme, font: tagFont) {
                    input(.newTag, text: "", placeholder: EditorTheme.frontMatterNewTagPlaceholder, label: "New tag", width: content.newTagWidth)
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
                .tooltipOnly("Add a tag")
                .accessibilityLabel(Text("Add Tag"))
            }
            // Not while a tag is typed: on iOS, an item taking the keyboard from its input as the menu closes breaks the
            // keyboard's connection, which then takes the keyboard from the input the item opened.
            if content.isEditable && !content.addsTag {
                moreMenu
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Tags"))
    }

    /// Buttons, which leave the keyboard in the new tag's input: what's typed there isn't committed before the pick.
    private var suggestions: some View {
        FlowLayout(spacing: tagGap) {
            ForEach(content.tagSuggestions, id: \.self) { tag in
                Button {
                    actions.pickTag(tag)
                } label: {
                    TagPill(theme: content.theme, font: tagFont, isAdding: true) {
                        Text(tag)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .tooltipOnly("Add the tag “\(tag)”")
                .accessibilityLabel(Text("Add tag \(tag)"))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Suggested Tags"))
    }

    @ViewBuilder
    private func fieldRow(_ row: FrontMatterHeaderContent.Row) -> some View {
        GridRow {
            Text(row.id.key)
                .foregroundStyle(.secondary)
                // As wide as the new field's input, so the values stay put as one opens, and as a name no wider lands.
                .frame(minWidth: newFieldWidth, alignment: .leading)
                .padding(.horizontal, inputInset)
                .contextMenu {
                    if content.isEditable {
                        Button("Remove Property") {
                            actions.removeField(row.id)
                        }
                    }
                }
                .accessibilityActions {
                    if content.isEditable {
                        Button("Remove Property") {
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
                        .padding(.horizontal, inputInset)
                } else {
                    input(.value(row.id), text: row.value, placeholder: "Value", label: row.id.key)
                }
            }
            if content.isEditable {
                removeButton(help: "Remove this property", label: "Remove property \(row.id.key)") {
                    actions.removeField(row.id)
                }
            }
        }
    }

    private var addPropertyButton: some View {
        Button("Add Property", action: actions.addField)
            .help(Text("Add a property to this note"))
            .buttonStyle(.borderless)
            .font(Font(detailFont))
            .foregroundStyle(Color(platform: content.theme.accent))
    }

    private var moreMenu: some View {
        Menu {
            Button("Add Property", action: actions.addField)
            if !content.isPending {
                Button("Edit as Text", action: actions.editYAML)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: (tagFont.pointSize * 1.1).rounded()))
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        // As tall as a pill, so on a touch screen it's as easy to hit as the add-tag pill beside it.
        .frame(minWidth: content.theme.frontMatterTagHeight, minHeight: content.theme.frontMatterTagHeight)
        .contentShape(Rectangle())
        // A menu takes the tint, not the foreground style: gray, as the add-tag pill.
        .tint(.secondary)
        .help(Text(content.isPending ? "Add a property to this note" : "Add a property, or edit this note’s tags and properties as text"))
        .accessibilityLabel(Text("More Options"))
    }

    private func removeButton(help: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .imageScale(.small)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .tooltipOnly(help)
        .accessibilityLabel(Text(label))
    }

    @ViewBuilder
    private func input(_ input: FrontMatterInput, text: String, placeholder: String, label: String, width: CGFloat? = nil) -> some View {
        let spec = FrontMatterField(
            input: input,
            text: text,
            placeholder: placeholder,
            label: label,
            font: input == .newTag ? tagFont : content.theme.bodyFont,
            width: width,
            allowsWritingTools: content.allowsWritingTools
        )
        if input == .newTag {
            // Its pill shows where it is.
            field(spec) { _ in }
        } else {
            FrontMatterInputBox(spec: spec, theme: content.theme, field: field)
        }
    }
}

/// One of the header's inputs, as each app's field shows it.
package struct FrontMatterField {
    package let input: FrontMatterInput
    package let text: String
    package let placeholder: String
    /// What VoiceOver calls it.
    package let label: String
    package let font: PlatformFont
    /// A fixed width, else as wide as it's offered.
    package let width: CGFloat?
    package let allowsWritingTools: Bool
}

/// An input in its box while it's empty or edits, so a blank one shows where to type and a filled one reads as the
/// value it holds. A new field's inputs hold nothing of the document, so they stay boxed until it's written.
private struct FrontMatterInputBox<Field: View>: View {
    let spec: FrontMatterField
    let theme: EditorTheme
    let field: (FrontMatterField, _ onEditing: @escaping (Bool) -> Void) -> Field
    @State private var isEditing = false

    var body: some View {
        let outset = EditorMetrics.frontMatterInputOutset
        let across = (theme.pointsPerEm * outset.width).rounded()
        return field(spec) { isEditing = $0 }
            .padding(.horizontal, across)
            .overlay {
                if isEditing || spec.text.isEmpty {
                    RoundedRectangle(cornerRadius: across)
                        .strokeBorder(
                            isEditing ? Color(platform: theme.accent) : Color(platform: .tertiaryLabelColor).opacity(0.6),
                            lineWidth: isEditing ? 1.5 : 1
                        )
                        .padding(.vertical, -(theme.pointsPerEm * outset.height).rounded())
                        .allowsHitTesting(false)
                }
            }
    }
}

/// A tag, or the new tag's input, on a wash of the accent; or, `isAdding`, the button that opens that input, outlined.
private struct TagPill<Label: View>: View {
    let theme: EditorTheme
    let font: PlatformFont
    var isAdding = false
    /// A circle around its label rather than a capsule inset beside it.
    var isRound = false
    @ViewBuilder let label: Label

    var body: some View {
        let size = theme.pointsPerEm
        let height = theme.frontMatterTagHeight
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
                    .stroke(Color(platform: .tertiaryLabelColor).opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .padding(0.5)
            )
        } else {
            content
                .foregroundStyle(Color(platform: theme.accent))
                .background(Capsule().fill(Color(platform: theme.accent).opacity(0.12)))
        }
    }
}
