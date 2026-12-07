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

    init() {}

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

/// Front matter as the rendered view shows it, over its block's slot (`BlockListView+FrontMatter.swift`): its
/// background stays clear, so the canvas's selection and find highlights show through.
struct FrontMatterHeader: View {
    let content: FrontMatterHeaderContent
    let onEditYAML: () -> Void

    var body: some View {
        let size = content.theme.pointsPerEm
        let rowGap = (size * EditorMetrics.frontMatterRowGap).rounded()
        VStack(alignment: .leading, spacing: rowGap) {
            if !content.tags.isEmpty {
                FlowLayout(spacing: (size * EditorMetrics.frontMatterTagGap).rounded()) {
                    ForEach(content.tags, id: \.self) { tag in
                        TagPill(tag: tag, theme: content.theme)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(Text("Tags"))
            }
            if !content.rows.isEmpty {
                let columnGap = (size * EditorMetrics.frontMatterColumnGap).rounded()
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: columnGap, verticalSpacing: rowGap) {
                    ForEach(content.rows) { row in
                        GridRow {
                            Text(row.id.key)
                                .foregroundStyle(.secondary)
                            // YAML the header can't edit shows as written, in code's face.
                            Text(row.value)
                                .font(Font(row.isFixed ? content.theme.codeFont : content.theme.bodyFont))
                                .foregroundStyle(row.isFixed ? HierarchicalShapeStyle.secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            if content.isEditable {
                HStack {
                    Spacer()
                    Button(action: onEditYAML) {
                        Text("Edit YAML")
                    }
                    .buttonStyle(.borderless)
                    .font(Font(content.theme.bodyFont.withSize((size * EditorMetrics.frontMatterDetailScale).rounded())))
                    .foregroundStyle(.secondary)
                    .help(Text("Show the front matter as YAML to edit it"))
                }
            }
            Divider()
                .padding(.top, (size * EditorMetrics.frontMatterDividerGap).rounded() - rowGap)
        }
        .font(Font(content.theme.bodyFont))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Front Matter"))
    }
}

private struct TagPill: View {
    let tag: String
    let theme: EditorTheme

    var body: some View {
        let size = theme.pointsPerEm
        let inset = EditorMetrics.frontMatterTagInset
        Text(tag)
            .font(Font(theme.bodyFont.withSize((size * EditorMetrics.frontMatterDetailScale).rounded())))
            .lineLimit(1)
            .padding(.horizontal, (size * inset.width).rounded())
            .padding(.vertical, (size * inset.height).rounded())
            .background(Capsule().fill(Color(nsColor: theme.accent).opacity(0.16)))
    }
}
