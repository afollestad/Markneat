import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Tables in the rendered view: a header and its rows in shared columns, aligned as the delimiter row says, styled text
/// and a line break in cells, a column narrowed until its text wraps, and a table wider than the column, cut off at its
/// edge where it scrolls.
extension SnapshotTests {
    static let tableDocument = """
    # Tables

    | Fruit | Color | Count |
    | :-- | :-: | --: |
    | **Apples** | Red<br>or green | 12 |
    | Pears | *Yellow* | 3 |
    | `Plums` | Purple | 140 |

    | Note | Detail |
    | --- | --- |
    | Long | A cell with enough text in it that its column narrows to fit the page, and its text wraps onto more lines. |

    | One | Two | Three | Four | Five | Six | Seven | Eight | Nine | Ten |
    | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
    | a | b | c | d | e | f | g | h | i | j |

    After the tables.

    """

    @Test
    @MainActor
    func renderedTables() {
        assertBothAppearances(TableDocument(markdown: Self.tableDocument), size: CGSize(width: 620, height: 520))
    }
}

private struct TableDocument: NSViewRepresentable {
    let markdown: String

    func makeNSView(context: Context) -> BlockListView {
        let list = BlockListView(theme: EditorTheme(textSize: 15, accent: SnapshotAccent.color))
        list.isEditable = true
        list.setDocument(MarkdownParser.parse(SourceBuffer(markdown)))
        return list
    }

    func updateNSView(_ view: BlockListView, context: Context) {}
}
