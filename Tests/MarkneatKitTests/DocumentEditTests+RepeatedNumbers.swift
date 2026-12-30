import Foundation
import Testing

@testable import MarkneatKit

/// Lists writing one number on every item (`1.` throughout), as items move into and within them.
extension DocumentEditTests {
    @Test(arguments: [
        ("1. a\n1. b\n1. c\n", 2..<3, 1, 0, "1. a\n1. c\n1. b\n"),
        ("1. a\n1. b\n", 1..<2, 0, 0, "1. b\n1. a\n"),
        ("1. a\n1. b\n1. c\n1. d\n", 2..<4, 0, 0, "1. c\n1. d\n1. a\n1. b\n"),
        ("1. a\n   1. x\n   1. y\n1. b\n", 1..<2, 4, 0, "1. a\n   1. y\n1. b\n1. x\n"),
        ("- p\n- q\n\nx\n\n1. a\n1. b\n", 0..<1, 4, 0, "- q\n\nx\n\n1. a\n1. p\n1. b\n"),
        ("0. a\n0. b\n0. c\n", 2..<3, 0, 0, "0. c\n0. a\n0. b\n")
    ])
    func aListRepeatingANumberKeepsItAsItemsMove(markdown: String, blocks: Range<Int>, slot: Int, depth: Int, expected: String) throws {
        try checkNumbers(moving: blocks, to: slot, depth: depth, in: markdown, expected: expected)
    }

    @Test(arguments: [
        ("1. a\n1. b\n3. c\n", 2..<3, 1, 0, "1. a\n2. c\n3. b\n"),
        ("1. a\n2. b\n", 1..<2, 0, 0, "1. b\n2. a\n"),
        ("1. a\n\nx\n\n1. b\n1. c\n", 2..<3, 1, 0, "1. a\n2. b\n\nx\n\n1. c\n")
    ])
    func aListRepeatingNoNumberCountsOnAsItemsMove(markdown: String, blocks: Range<Int>, slot: Int, depth: Int, expected: String) throws {
        try checkNumbers(moving: blocks, to: slot, depth: depth, in: markdown, expected: expected)
    }

    @Test(arguments: [
        (ItemEdit.indent, 3, "1. a\n   1. x\n   1. y\n1. b\n1. c\n", "1. a\n   1. x\n   1. y\n   1. b\n1. c\n"),
        (.outdent, 1, "1. a\n   - x\n1. b\n", "1. a\n1. x\n1. b\n"),
        (.outdent, 3, "1. a\n1. b\n   1. x\n   1. y\n", "1. a\n1. b\n   1. x\n1. y\n")
    ])
    func aListRepeatingANumberKeepsItAsItemsIndentAndOutdent(edit: ItemEdit, index: Int, markdown: String, expected: String) {
        checkNumbers(after: edit, at: index, in: markdown, expected: expected)
    }

    @Test
    func anItemTypedAfterAListRepeatingANumberRepeatsIt() {
        var document = MarkdownParser.parse(SourceBuffer("1. a\n1. b\n\nx\n"))
        document.replaceContent(at: 2, with: .inline(InlineContent(text: "1. c")))
        document.apply(.ordered(number: 1, delimiter: UInt8(ascii: ".")), length: 3, at: 2)
        #expect(written(document) == "1. a\n1. b\n1. c\n")
        #expect(readsBack(document))
    }
}
