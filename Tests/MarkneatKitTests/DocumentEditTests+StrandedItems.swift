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
        ("1. a\n2.\n3. | h | i |\n   |---|---|\n   | j | k |\n\n   c\n", 2, "1. a\n2.\n\n3. c\n")
    ])
    func deletingATableThatOpensAnItemStrandsNoneUnderIt(source: String, header: Int, expected: String) {
        check(source, expected) { document in
            _ = document.apply(.deleteTable, at: DocumentPosition(index: header, offset: 0))
        }
    }
}
