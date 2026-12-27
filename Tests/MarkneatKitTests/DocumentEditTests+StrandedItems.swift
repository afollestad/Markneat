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
}
