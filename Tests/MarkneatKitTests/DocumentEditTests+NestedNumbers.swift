import Foundation
import Testing

@testable import MarkneatKit

/// The numbers a save writes in a list an edit moves: the file's own, unless the list itself gains or loses an item.
extension DocumentEditTests {
    enum ItemEdit {
        case indent, outdent, unwrap, join, split, quote
    }

    @Test(arguments: [
        (ItemEdit.indent, 1, "- a\n- c\n  1. m\n  3. n\n", "- a\n  - c\n    1. m\n    3. n\n"),
        (.outdent, 1, "- a\n  - c\n    1. m\n    3. n\n", "- a\n- c\n  1. m\n  3. n\n"),
        // The item after it, which goes in it, keeps its nested list's numbers too.
        (.outdent, 1, "- a\n  - c\n  - d\n    1. m\n    3. n\n", "- a\n- c\n  - d\n    1. m\n    3. n\n"),
        (.outdent, 1, "- a\n- c\n\n  1. m\n  3. n\n", "- a\n\nc\n\n1. m\n3. n\n"),
        (.unwrap, 0, "- c\n  1. m\n  3. n\n", "c\n\n1. m\n3. n\n"),
        (.join, 1, "- a\n- c\n  1. m\n  3. n\n", "- ac\n  1. m\n  3. n\n"),
        (.join, 2, "- a\n  1. m\n- c\n  1) x\n  3) y\n", "- a\n  1. mc\n\n  1) x\n  3) y\n"),
        (.split, 0, "- ac\n  1. m\n  3. n\n", "- a\n- c\n  1. m\n  3. n\n"),
        (.quote, 0, "1. m\n3. n\n", "> 1. m\n> 3. n\n")
    ])
    func aListMovedWholeKeepsItsNumbers(edit: ItemEdit, index: Int, markdown: String, expected: String) {
        checkNumbers(after: edit, at: index, in: markdown, expected: expected)
    }

    @Test(arguments: [
        // Lists that meet number on from each other.
        (ItemEdit.outdent, 0, "- c\n  1. m\n  3. n\n\n7. x\n9. y\n", "c\n\n1. m\n2. n\n3. x\n4. y\n"),
        // The list an item leaves, and the one it joins.
        (.outdent, 1, "- a\n  1. c\n  3. m\n  5. n\n", "- a\n- c\n  1. m\n  2. n\n"),
        (.indent, 3, "- a\n  1. m\n  3. n\n- c\n", "- a\n  1. m\n  2. n\n  3. c\n"),
        (.indent, 1, "1. a\n3. c\n   1. m\n   3. n\n5. d\n", "1. a\n   1. c\n      1. m\n      3. n\n2. d\n"),
        (.unwrap, 1, "- a\n  1. c\n  3. m\n  5. n\n", "- a\n\n  c\n  1. m\n  2. n\n")
    ])
    func aListThatGainsOrLosesAnItemRenumbers(edit: ItemEdit, index: Int, markdown: String, expected: String) {
        checkNumbers(after: edit, at: index, in: markdown, expected: expected)
    }

    private func checkNumbers(after edit: ItemEdit, at index: Int, in markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let done = switch edit {
        case .indent: document.indentItem(at: index)
        case .outdent: document.outdentItem(at: index)
        case .unwrap: document.unwrapStart(at: index)
        case .join: document.mergeWithPrevious(at: index) != nil
        case .split: document.split(at: DocumentPosition(index: index, offset: 1)) != nil
        case .quote: document.apply(.quote, to: index..<document.leaves.count) != nil
        }
        #expect(done)
        #expect(written(document) == expected)
        #expect(readsBack(document))
        #expect(Self.lists(of: document) == Self.lists(of: MarkdownParser.parse(SourceBuffer(written(document)))))
    }
}
