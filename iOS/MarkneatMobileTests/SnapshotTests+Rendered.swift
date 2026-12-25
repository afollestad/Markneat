import MarkneatEditorCore
import MarkneatKit
import SwiftUI
import Testing

@testable import MarkneatMobile

extension SnapshotTests {
    @Test(arguments: [ColorScheme.light, .dark])
    func renderedDocument(colorScheme: ColorScheme) throws {
        let source = """
        ---
        title: Garden
        tags: [plans, spring]
        ---
        # Spring planting

        Beds go in **after** the last frost, with *mulch* and [notes](https://example.com) on `soil`.

        > Plant what you'll eat.
        > Water early.

        - Tomatoes
          - Cherry
        - [x] Turn the soil
        - [ ] Order seeds

        1. Sow
        2. Thin

        ```swift
        let beds = ["north", "south", "east", "west"].map { Bed(named: $0, depth: 30, sunlight: .full, watered: true) }
        ```

        | Bed | Crop | Sun |
        |:----|:----:|----:|
        | North | Peas | Partial |
        | South | Tomatoes | Full |

        ---

        The end.
        """
        let controller = EditorController()
        let inputs = RenderedEditorInputs(
            document: MarkdownParser.parse(SourceBuffer(source)),
            generation: 1,
            theme: EditorTheme(textSize: 15, accent: .systemPink),
            allowsWritingTools: true,
            controller: controller
        )

        try assertMobileSnapshot(MarkdownEditorView(inputs), named: colorScheme == .dark ? "dark" : nil, colorScheme: colorScheme)
    }
}

extension SnapshotTests {
    /// Every state of the tags and properties: saved, adding, with nothing added yet, and with only tags.
    @Test func frontMatterHeaderStates() throws {
        let theme = EditorTheme(textSize: 15, accent: .systemPink)
        let fields = try #require(FrontMatterFields(reading: "---\ntitle: Garden\ntags: [plans, spring]\n---"))
        let saved = FrontMatterHeaderContent(fields: fields, isEditable: true, theme: theme)
        var adding = saved
        adding.addsTag = true
        adding.addsField = true
        adding.newTagWidth = theme.frontMatterNewTagWidth(for: "")
        adding.tagSuggestions = ["travel", "recipes"]
        var opened = FrontMatterHeaderContent(pendingWithTheme: theme)
        opened.addsField = true
        let tagsOnly = try FrontMatterHeaderContent(
            fields: #require(FrontMatterFields(reading: "---\ntags: [plans, spring]\n---")),
            isEditable: true,
            theme: theme
        )

        try assertMobileSnapshot(
            VStack(spacing: 40) {
                ForEach(Array([saved, adding, opened, tagsOnly].enumerated()), id: \.offset) { _, content in
                    FrontMatterHeader(content: content, actions: FrontMatterHeaderActions()) { field, onEditing in
                        FrontMatterTextField(spec: field, actions: FrontMatterHeaderActions(), onEditing: onEditing)
                    }
                }
            }
            .padding(.horizontal, EditorMetrics.columnMargin)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 80)
        )
    }
}
