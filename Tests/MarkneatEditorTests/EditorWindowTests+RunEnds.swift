import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor

/// Edits inside a plain run whose source shows its text another way (escapes, entities): only what changed is written
/// afresh, and each piece of the run keeps only the ends it holds.
extension EditorWindowTests {
    /// Typing inside a plain run writes only what was typed afresh: the run's untouched start and end keep their source,
    /// a formula's escapes and all.
    @Test
    func typingInsideARunKeepsItsEnds() {
        // Both ends hold escapes that written afresh from their text would lose.
        let editing = Editing("Euler: $\\{a\\}$ and $\\{x\\}$.\n")
        defer { editing.close() }
        let and = (editing.text(0) as NSString).range(of: "and").location
        editing.place(0, and + 1)
        editing.type("x")
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == "Euler: $\\{a\\}$ axnd $\\{x\\}$.\n")
    }

    /// Text that lands in a run without the run's origin (inserted with attributes of its own) splits it in pieces: the
    /// first keeps the run's start as written, the last its end, and only the text between is written anew; neither
    /// takes the other end's bytes, which can show the same text written another way.
    @Test(arguments: [
        ("Euler: $\\{a\\}$ and $\\{x\\}$.\n", "and", 1, "Euler: $\\{a\\}$ aZnd $\\{x\\}$.\n"),
        ("x\\_y, x_y\n", ", x_y", 2, "x\\_y, Zx_y\n")
    ])
    func aRunInPiecesKeepsItsEnds(_ markdown: String, after mark: String, plus delta: Int, _ expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let storage = try #require(view.textStorage)
        let offset = (storage.string as NSString).range(of: mark).location + delta
        storage.replaceCharacters(in: NSRange(location: offset, length: 0), with: NSAttributedString(string: "Z"))
        view.didChangeText()
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == expected)
    }

    /// Only a run's first piece keeps its start, and only its last its end, even where another piece's text shows the
    /// same: a first piece edited inside, and a middle piece, are written afresh (here, as their own bytes) rather than
    /// take the run's start or end, which shows the same text written otherwise (`&amp;` for their `&`).
    @Test(arguments: [
        ("xc&d c&amp;d\n", [(NSRange(location: 0, length: 1), ""), (NSRange(location: 3, length: 0), "Z")], "c&dZ c&amp;d\n"),
        ("c&amp;d c&d c&amp;d\n", [(NSRange(location: 7, length: 0), "Z"), (NSRange(location: 3, length: 0), "Z")], "c&amp;dZ c&dZ c&amp;d\n"),
        ("c&amp;d c&d c&amp;d\n", [(NSRange(location: 8, length: 0), "Z"), (NSRange(location: 4, length: 0), "Z")], "c&amp;d Zc&d Zc&amp;d\n")
    ])
    func onlyARunsOuterPiecesKeepItsEnds(_ markdown: String, edits: [(NSRange, String)], _ expected: String) throws {
        let editing = Editing(markdown)
        defer { editing.close() }
        editing.place(0, 0)
        let view = try #require(editing.focused)
        let storage = try #require(view.textStorage)
        for (range, text) in edits {
            storage.replaceCharacters(in: range, with: NSAttributedString(string: text))
        }
        view.didChangeText()
        #expect(String(utf8: MarkdownSerializer.serialize(editing.document).bytes) == expected)
    }
}
