import AppKit
import MarkneatEditorCore
import MarkneatKit
import Testing

@testable import MarkneatEditor

extension EditorWindowTests {
    /// Code can't take text in, so the emptied item simply goes.
    @Test
    func deletingAnEmptiedItemAfterCodeStrandsNoneUnderIt() {
        let editing = Editing("```\ncode\n```\n\n- a\n  - c\n    - d\n")
        defer { editing.close() }
        editing.place(1, 1)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.place(0, 4)
        editing.press(#selector(NSResponder.deleteForward(_:)))
        #expect(editing.markdown == "```\ncode\n```\n\n- c\n  - d\n")
        #expect(editing.caret == DocumentPosition(index: 0, offset: 4))
    }

    @Test(arguments: [
        ("1. Run:\n   ```\n   npm i\n   ```\n2. b\n   - c\n   - d\n3. e\n", 2, "1. Run:\n   ```\n   npm i\n   ```\n   - c\n   - d\n2. e\n"),
        ("- t\n\n  <div>\n  hi\n  </div>\n\n- b\n  - c\n", 2, "- t\n\n  <div>\n  hi\n  </div>\n\n  - c\n")
    ])
    func backspacingAnEmptiedItemAfterCodeStrandsNoneUnderIt(markdown: String, item: Int, expected: String) {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(item, 1)
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        editing.press(#selector(NSResponder.deleteBackward(_:)))
        #expect(editing.markdown == expected)
        #expect(editing.caret?.index == item - 1)
    }

    @Test
    func deletingATableAboveADividerLeavesACaret() {
        let editing = Editing("Intro.\n\n| a | b |\n|---|---|\n| c | d |\n\n---\n\nAfter.\n")
        defer { editing.close() }
        editing.place(1, 0)
        editing.list.engine.applyTableCommand(.deleteTable)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
        #expect(editing.markdown == "Intro.\n\n---\n\nAfter.\n")
    }
}
