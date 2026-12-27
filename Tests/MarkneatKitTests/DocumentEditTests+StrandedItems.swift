import MarkneatKit
import Testing

/// Edits that take all the text a list item opens with: what's nested in it isn't left under an empty marker.
extension DocumentEditTests {
    /// Each edits a document; it saves as `expected`, read back as shown.
    private func check(_ source: String, _ expected: String, _ edit: (inout MarkdownDocument) -> Void) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        edit(&document)
        let serialized = MarkdownSerializer.serialize(document)
        #expect(String(utf8: serialized.bytes) == expected)
        #expect(!serialized.isReparsed)
    }

    @Test(arguments: [
        ("- foo\n  - c\n", "- x\n- y\n", "- x\n- y\n  - c\n"),
        ("- foo\n  - c\n- d\n", "- x\n- y\n", "- x\n- y\n  - c\n- d\n"),
        ("1. foo\n   - c\n2. d\n", "- x\n- y\n", "1. x\n2. y\n   - c\n3. d\n"),
        ("- foo\n\n  more\n", "- x\n- y\n", "- x\n\n- y\n\n  more\n"),
        ("- foo\n- d\n", "- x\n- y\n", "- x\n- y\n- d\n")
    ])
    func itemsPastedOverAnItemsTextTakeWhatItHolds(source: String, pasted: String, expected: String) {
        check(source, expected) { document in
            let length = document.content(at: 0).length
            document.delete(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: length))
            _ = document.paste(DocumentFragment(markdown: pasted), at: DocumentPosition(index: 0, offset: 0))
        }
    }

    @Test(arguments: [
        ("- foo\n  1. bar\n     - c\n  2. e\n  3. f\n", "- x\n  1. m\n", "- x\n  1. m\n\n  - c\n\n  1. e\n  2. f\n"),
        ("- foo\n  - bar\n    1. c\n  - e\n", "- x\n  - m\n", "- x\n  - m\n\n  1. c\n\n  - e\n"),
        ("- foo\n  - bar\n    - c\n  - e\n", "- x\n- y\n", "- x\n- y\n  - c\n  - e\n"),
        ("intro\n\n- b\n  - c\n- d\n", "intro\n\n- b\n", "intro\n\n- b\n  - c\n- d\n"),
        ("## Plan\n\n- [ ] b\n  - [ ] c\n- [ ] d\n", "- [ ] x\n", "- [ ] x\n  - [ ] c\n- [ ] d\n")
    ])
    func itemsPastedOverTwoBlocksTakeWhatTheSecondHolds(source: String, pasted: String, expected: String) {
        check(source, expected) { _ = $0.paste(DocumentFragment(markdown: pasted), overBlocks: 0..<2) }
    }

    /// `emptying`: the item's text is deleted first, which leaves a paragraph rather than an item the file has empty.
    @Test(arguments: [
        ("-\n- b\n  - c\n", "- b\n  - c\n", false),
        ("- a\n-\n- b\n  - c\n- d\n", "- a\n- b\n  - c\n- d\n", false),
        ("-\n- b\n\n  more\n", "- b\n\n  more\n", false),
        ("- a\n  - c\n    - d\n  - e\n", "- c\n  - d\n  - e\n", true),
        ("- a\n  - c\n- d\n", "- c\n- d\n", true),
        ("1. a\n   - c\n3. b\n", "1. c\n3. b\n", true),
        ("- a\n  - [x] c\n  - [ ] d\n", "- [x] c\n  - [ ] d\n", true),
        ("- a\n  - [x] c\n\n    more\n", "- [x] c\n\n  more\n", true),
        ("- [ ] a\n  - [x] 1. c\n", "- [x] 1. c\n", true),
        ("> - a\n> -\n\n- [x] c\n- [ ] d\n", "> - a\n> - c\n\n- [ ] d\n", false),
        ("-\n- [x] c\n", "- [x] c\n", false),
        ("- a\n\n  more\n", "- more\n", true),
        ("- a\n  > q\n", "- > q\n", true),
        ("- a\n  - > q\n\n    more\n", "- > q\n\n  more\n", true)
    ])
    func aBlockJoinedIntoAnEmptyItemTakesItsPlace(source: String, expected: String, emptying: Bool) {
        check(source, expected) { document in
            if emptying {
                document.delete(from: DocumentPosition(index: 0, offset: 0), to: DocumentPosition(index: 0, offset: 1))
            }
            let index = (1..<document.leaves.count).first { document.content(at: $0 - 1).length == 0 } ?? 1
            _ = document.mergeWithPrevious(at: index)
        }
    }

    @Test(arguments: [
        ("- | h | i |\n  |---|---|\n  | j | k |\n  - c\n  - d\n- e\n", 0, "- c\n- d\n- e\n"),
        ("- a\n- | h | i |\n  |---|---|\n  | j | k |\n\n  - c\n- e\n", 1, "- a\n\n  - c\n- e\n"),
        ("1. a\n2.\n3. | h | i |\n   |---|---|\n   | j | k |\n\n   c\n", 2, "1. a\n2.\n\n3. c\n"),
        ("1. a\n2. | h | i |\n   |---|---|\n   | j | k |\n\n   c\n3. d\n", 1, "1. a\n\n2. c\n3. d\n")
    ])
    func deletingATableThatOpensAnItemStrandsNoneUnderIt(source: String, header: Int, expected: String) {
        check(source, expected) { document in
            _ = document.apply(.deleteTable, at: DocumentPosition(index: header, offset: 0))
        }
    }

    /// `offset` is in the first block, and the selection ends after the first letter of block `end`.
    @Test(arguments: [
        ("***\n\n- b\n  - hello\n", 0, 2, "- ello\n"),
        ("***\n\n- b\n  - hello\n", 1, 2, "***\n\n- ello\n"),
        ("***\n\n- b\n  - hello\n    - d\n  - e\n- f\n", 0, 2, "- ello\n  - d\n- e\n- f\n"),
        ("***\n\n- hello\n  - c\n", 0, 1, "- ello\n  - c\n"),
        ("***\n\n- - hello\n", 0, 1, "- - ello\n"),
        ("***\n\n- b\n\n  hello\n", 0, 2, "- ello\n"),
        ("***\n\n- a\n  - ***\n    - c\n", 0, 2, "- c\n"),
        ("| a |\n| --- |\n\n- b\n  - hello\n", 0, 3, "- ello\n"),
        ("| ab |\n| --- |\n\n- b\n  - hello\n", 1, 3, "| ab |\n| --- |\n\n- ello\n"),
        ("***\n\n- | t |\n  | --- |\n\n  - c\n", 0, 1, "- c\n"),
        ("***\n\n- - | t |\n    | --- |\n\n  more\n", 0, 1, "- more\n")
    ])
    func aDeleteFromWhatJoinsNoTextLeavesNoItemEmpty(source: String, offset: Int, end: Int, expected: String) {
        check(source, expected) { document in
            document.delete(from: DocumentPosition(index: 0, offset: offset), to: DocumentPosition(index: end, offset: 1))
        }
    }

    @Test(arguments: [
        ("- a\n- ***\n\n  hello\n- c\n", 2, "- a\n- ello\n- c\n"),
        ("- a\n- ***\n\n  > hello\n- c\n", 2, "- a\n- > ello\n- c\n"),
        ("- a\n- ***\n\n  - hello\n- c\n", 2, "- a\n  - ello\n- c\n"),
        ("1. a\n2. | t |\n   | --- |\n   | u |\n\n   hello\n3. c\n", 4, "1. a\n\n2. ello\n3. c\n")
    ])
    func aDeleteFromAnItemsFirstBlockLeavesItsText(source: String, end: Int, expected: String) {
        check(source, expected) { document in
            document.delete(from: DocumentPosition(index: 1, offset: 0), to: DocumentPosition(index: end, offset: 1))
        }
    }

    @Test
    func aHeaderLeftBeforeAnotherTableStaysATable() {
        check("| ab |\n| --- |\n| c |\n\n| d |\n| --- |\n", "| ab |\n| --- |\n\n| d |\n| --- |\n") { document in
            document.delete(from: DocumentPosition(index: 0, offset: 1), to: DocumentPosition(index: 2, offset: 1))
        }
    }

    /// The emptied paragraph is where what's typed over them goes.
    @Test(arguments: [
        ("<div>one</div>\n\n- <div>two</div>\n\n  - c\n", 0, "X\n\n- c\n"),
        ("- <div>one</div>\n\n  - <div>two</div>\n\n    - c\n", 0, "- X\n\n  - c\n"),
        ("1. a\n2. <div>one</div>\n\n   <div>two</div>\n3. c\n", 1, "1. a\n\n2. X\n\n3. c\n"),
        ("- a\n\n  <div>one</div>\n- <div>two</div>\n\n  more\n- c\n", 1, "- a\n\n  X\n\n- more\n- c\n")
    ])
    func typingOverHTMLShownWholeStaysInItsItem(source: String, index: Int, expected: String) {
        check(source, expected) { document in
            let position = document.delete(
                from: DocumentPosition(index: index, offset: 0),
                to: DocumentPosition(index: index + 1, offset: 14),
                whole: [index, index + 1]
            )
            document.replaceText(in: 0..<0, ofLeaf: position.index, with: "X")
        }
    }
}
