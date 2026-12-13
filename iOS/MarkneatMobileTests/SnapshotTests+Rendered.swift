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
            controller: controller
        )

        try assertMobileSnapshot(MarkdownEditorView(inputs), named: colorScheme == .dark ? "dark" : nil, colorScheme: colorScheme)
    }
}
