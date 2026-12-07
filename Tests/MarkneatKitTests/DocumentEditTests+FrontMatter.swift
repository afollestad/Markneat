import Testing

@testable import MarkneatKit

/// `editFrontMatter`: the header's edits as document changes that save as written.
extension DocumentEditTests {
    @Test(arguments: [
        ("Body\n", "---\ntags: [travel]\n---\n\nBody\n"),
        ("# Head\n", "---\ntags: [travel]\n---\n\n# Head\n"),
        ("---\n\nAfter a divider\n", "---\ntags: [travel]\n---\n\n---\n\nAfter a divider\n")
    ])
    func addingATagMakesFrontMatterFirst(markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let applied = document.editFrontMatter(.addTag("travel"))
        #expect(applied)
        #expect(document.leaves[0].kind == .frontMatter)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func editsLeaveEveryOtherByteAsWritten() throws {
        var document = MarkdownParser.parse(SourceBuffer("---\r\ntitle: Old # c\r\ntags: [a]\r\n---\r\n\r\nBody  *x*\r\n"))
        let fields = try #require(document.frontMatterFields())
        let title = try #require(fields.fields.first).id
        let setTitle = document.editFrontMatter(.setValue(title, value: "New"))
        let addedTag = document.editFrontMatter(.addTag("b"))
        #expect(setTitle && addedTag)
        #expect(written(document) == "---\r\ntitle: New # c\r\ntags: [a, b]\r\n---\r\n\r\nBody  *x*\r\n")
        #expect(readsBack(document))
    }

    @Test
    func removingWhatsLeftKeepsEmptyFrontMatter() {
        var document = MarkdownParser.parse(SourceBuffer("---\ntags: [a]\n---\n\nBody\n"))
        let applied = document.editFrontMatter(.removeTag("a"))
        #expect(applied)
        #expect(document.leaves[0].kind == .frontMatter)
        #expect(written(document) == "---\n---\n\nBody\n")
        #expect(document.frontMatterFields()?.fields.isEmpty == true)
        #expect(readsBack(document))
    }

    @Test(arguments: [
        ("---\n---\n\nBody\n", "---\ntags: [a]\n---\n\nBody\n"),
        ("---\ntitle: t\n...\n\nBody\n", "---\ntitle: t\ntags: [a]\n...\n\nBody\n"),
        ("---\ntitle: t\n---\n", "---\ntitle: t\ntags: [a]\n---\n")
    ])
    func addingATagToFrontMatterReadsBack(markdown: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let applied = document.editFrontMatter(.addTag("a"))
        #expect(applied)
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    @Test
    func editsThatDontApplyChangeNothing() {
        let original = MarkdownParser.parse(SourceBuffer("---\ntags: [a]\n---\n\nBody\n"))
        var document = original
        let addedTaken = document.editFrontMatter(.addTag("A"))
        let removedMissing = document.editFrontMatter(.removeTag("z"))
        #expect(!addedTaken && !removedMissing)
        #expect(document.leaves.isIdentical(to: original.leaves))
        var bare = MarkdownParser.parse(SourceBuffer("Body\n"))
        let applied = bare.editFrontMatter(.removeTag("a"))
        #expect(!applied)
    }

    @Test(arguments: [
        "---\n- a\n- b\n---\n\nBody\n",
        "---\nabout: |\n" + String(repeating: "  x\n", count: 450) + "---\n\nBody\n",
        "---\ntitle: " + String(repeating: "x", count: 17_000) + "\n---\n\nBody\n"
    ])
    func frontMatterTheHeaderCantShowReadsAsNil(markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        #expect(document.leaves[0].kind == .frontMatter)
        #expect(document.frontMatterFields() == nil)
    }
}
