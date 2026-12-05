import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The outline inspector's headings, the status bar's word counts, and File ▸ Export as HTML….
struct DocumentOutlineTests {
    /// Every heading, setext or ATX, in a container or not, with its level and its text on one line.
    @Test
    func headingsListEveryHeadingInOrder() {
        let document = MarkdownParser.parse(SourceBuffer("""
        # Trip **plans**

        Intro.

        Packing
        -------

        > ### Quoted *heading*

        - #### In a list<br>broken

        ```
        # not a heading
        ```

        """))
        let headings = DocumentOutline.headings(of: document)
        #expect(headings.map(\.title) == ["Trip plans", "Packing", "Quoted heading", "In a list broken"])
        #expect(headings.map(\.level) == [1, 2, 3, 4])
        #expect(headings.map(\.leaf) == [0, 2, 3, 4])
        #expect(headings.map(\.id) == headings.map { document.leaves[$0.leaf].id })
    }

    /// A heading with an anchor before its text (`<a id>` around nothing, which shows as written) is titled whole, and
    /// find reads it whole: its parse measured the pair as hidden, cutting the text it shows short by the tags.
    @Test
    func aHeadingWithAnAnchorIsTitledWhole() {
        let document = MarkdownParser.parse(SourceBuffer("## <a id=\"faq\"></a>FAQ\n\nSee <b><a name=\"x\"></a></b> it.\n"))
        #expect(DocumentOutline.headings(of: document).map(\.title) == ["<a id=\"faq\"></a>FAQ"])
        let text = DocumentText(document)
        #expect(text.text(ofLeaf: 1) == "See <a name=\"x\"></a> it.")
    }

    /// Prose counts and code doesn't; a selection's count adds whole blocks from their totals and cuts the blocks at its
    /// ends, agreeing with the document's count over the whole of it.
    @Test
    func wordsCountProseAcrossASelection() {
        let document = MarkdownParser.parse(SourceBuffer("""
        # Two words

        Three more words.

        ```
        let code = "not words"
        ```

        | One | Two cells |
        | --- | --- |

        Last line here.

        """))
        let total = DocumentOutline.wordCount(of: document)
        #expect(total == 2 + 3 + 3 + 3)
        let start = DocumentPosition(index: 0, offset: 0)
        let end = DocumentPosition(index: document.leaves.count - 1, offset: 15)
        #expect(DocumentOutline.wordCount(of: document, from: start, to: end) == total)
        // "words" through "more", backward.
        #expect(DocumentOutline.wordCount(of: document, from: DocumentPosition(index: 1, offset: 10), to: DocumentPosition(index: 0, offset: 4)) == 3)
        #expect(DocumentOutline.wordCount(of: document, from: DocumentPosition(index: 1, offset: 6), to: DocumentPosition(index: 1, offset: 15)) == 2)
        // Inside code, nothing.
        #expect(DocumentOutline.wordCount(of: document, from: DocumentPosition(index: 2, offset: 0), to: DocumentPosition(index: 2, offset: 10)) == 0)
    }

    /// A selection to the end of a paragraph with a footnote's marker counts its last words, the marker none, as the
    /// document's total does: its summary is measured again once the note's label is read.
    @Test(arguments: ["See this[^1] or a\n\n[^1]: note\n", "[^1]: note\n\nSee this[^1] or a\n"])
    func aSelectionToTheEndOfAParagraphWithAFootnoteCountsItsLastWords(_ markdown: String) {
        let document = MarkdownParser.parse(SourceBuffer(markdown))
        let index = markdown.hasPrefix("[^") ? 1 : 0
        let text = PlainTextProjection.text(of: document.content(at: index))
        #expect(text == "See this\u{FFFC} or a")
        #expect(document.leaves[index].summary.displayLength == text.utf16.count)
        let shown = DocumentPosition(index: index, offset: text.utf16.count)
        // "this", "or", "a".
        #expect(DocumentOutline.wordCount(of: document, from: DocumentPosition(index: index, offset: 4), to: shown) == 3)
        #expect(DocumentOutline.wordCount(of: document) == 4)
    }

    /// A selection growing to a block's end counts on as its text reads, where the block's summary counts a word split by
    /// emphasis as two.
    @Test
    func aSelectionReachingABlocksEndCountsItsText() {
        let document = MarkdownParser.parse(SourceBuffer("foo**bar** baz\n"))
        let shown = PlainTextProjection.text(of: document.content(at: 0)).utf16.count
        let start = DocumentPosition(index: 0, offset: 0)
        #expect(DocumentOutline.wordCount(of: document, from: start, to: DocumentPosition(index: 0, offset: shown - 1)) == 2)
        #expect(DocumentOutline.wordCount(of: document, from: start, to: DocumentPosition(index: 0, offset: shown)) == 2)
    }

    /// An edited block with hard breaks and images counts the words a parse of it does, and so does a selection of it: a
    /// break and an image part words, and neither is one, where the edit's count read their stand-in characters as letters.
    @Test
    func anEditedBlockCountsBreaksAndImagesAsItsParseDoes() {
        var document = MarkdownParser.parse(SourceBuffer("Words here\\\nmore\n\nSee ![a](x.png) it\n\nLast one.<br>\n"))
        let parsed = (0..<3).map { document.leaves[$0].summary.words }
        #expect(parsed == [3, 2, 2])
        let replaced = [
            document.replaceText(in: 0..<5, ofLeaf: 0, with: "Many"),
            document.replaceText(in: 0..<3, ofLeaf: 1, with: "Saw"),
            document.replaceText(in: 0..<4, ofLeaf: 2, with: "Past")
        ]
        #expect(replaced == [true, true, true])
        #expect((0..<3).map { document.leaves[$0].summary.words } == parsed)
        let selected = (0..<3).map { index in
            let shown = PlainTextProjection.text(of: document.content(at: index)).utf16.count
            return DocumentOutline.wordCount(
                of: document,
                from: DocumentPosition(index: index, offset: 0),
                to: DocumentPosition(index: index, offset: shown)
            )
        }
        #expect(selected == parsed)
    }

    /// An edited block counts no words in HTML it shows as written (a tag the editor doesn't render, an empty anchor, a
    /// comment), as its parse doesn't, and nor does a selection of it: the edit's count read a tag's name and attributes
    /// as words.
    @Test
    func anEditedBlockCountsNoWordsInHTMLShownAsWritten() {
        var document = MarkdownParser.parse(SourceBuffer(
            "Hi <a name=\"top\"></a> there\n\nPress <kbd>Cmd</kbd> now\n\nOpen <span class=\"x\"> tag\n\nSee <!-- a note --> it\n\n"
                + "| Name | Note |\n| --- | --- |\n| Ann <sup>2</sup> | ok |\n"
        ))
        let leaves = [0, 1, 2, 3, 6]
        let parsed = leaves.map { document.leaves[$0].summary.words }
        #expect(parsed == [2, 3, 2, 2, 3])
        let selected = { (index: Int) in
            DocumentOutline.wordCount(
                of: document,
                from: DocumentPosition(index: index, offset: 0),
                to: DocumentPosition(index: index, offset: PlainTextProjection.text(of: document.content(at: index)).utf16.count)
            )
        }
        #expect(leaves.map(selected) == parsed)
        let replaced = leaves.map { document.replaceText(in: 0..<2, ofLeaf: $0, with: "Yo") }
        #expect(replaced == Array(repeating: true, count: leaves.count))
        #expect(leaves.map { document.leaves[$0].summary.words } == parsed)
        #expect(leaves.map(selected) == parsed)
        // From inside `<kbd>` to inside `</kbd>`: only "Cmd".
        #expect(DocumentOutline.wordCount(
            of: document, from: DocumentPosition(index: 1, offset: 8), to: DocumentPosition(index: 1, offset: 16)
        ) == 1)
    }

    /// The page holds the document's HTML (a hard break as `<br>`) under the style given, its local images (an HTML
    /// block's in `<pre>` too) pointed into the folder beside it, once each, and web images left as they are.
    @Test
    func exportedPagesCarryTheirImages() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("png", to: "Notes/assets/photo one.png")
        try folder.write("png", to: "Notes/other/photo one.png")
        try folder.write("""
        # Trip & plans

        First line\\
        second line ![a](assets/photo%20one.png) ![b](other/photo%20one.png)

        ![again](assets/photo%20one.png) ![web](https://example.com/x.png) ![gone](missing.png)

        <p align="center"><img src="other/photo one.png" width="20"></p>

        <pre><img src="assets/photo one.png"></pre>

        """, to: "Notes/Trip.md")
        let directory = folder.url.appendingPathComponent("Notes")
        let document = MarkdownParser.parse(SourceBuffer(try contents(of: directory.appendingPathComponent("Trip.md"))))
        let css = "body { color: red; }\n"
        let page = HTMLExporter.page(of: document, title: "Trip & plans", css: css, imagesIn: directory, assetsFolder: "Trip_files")
        #expect(page.html.contains("<title>Trip &amp; plans</title>"))
        #expect(page.html.contains("<style>\nbody { color: red; }\n</style>"))
        #expect(page.html.contains("First line<br>\nsecond line"))
        #expect(page.html.contains(#"<img src="Trip_files/photo%20one.png" alt="a">"#))
        #expect(page.html.contains(#"<img src="Trip_files/photo%20one-2.png" alt="b">"#))
        #expect(page.html.contains(#"<img src="Trip_files/photo%20one.png" alt="again">"#))
        #expect(page.html.contains(#"<img src="https://example.com/x.png" alt="web">"#))
        #expect(page.html.contains(#"<img src="missing.png" alt="gone">"#))
        #expect(page.html.contains(#"<img src="Trip_files/photo%20one-2.png" width="20">"#))
        // A browser shows an image in `<pre>` too.
        #expect(page.html.contains(#"<pre><img src="Trip_files/photo%20one.png"></pre>"#))
        #expect(page.assets.map(\.name) == ["photo one.png", "photo one-2.png"])

        let destination = folder.url.appendingPathComponent("Export/Trip.html")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await HTMLExporter.export(document, title: "Trip & plans", css: "", imagesIn: directory, to: destination)
        #expect(try contents(of: destination).contains("<h1>Trip &amp; plans</h1>"))
        let copied = try FileManager.default.contentsOfDirectory(atPath: folder.url.appendingPathComponent("Export/Trip_files").path)
        #expect(Set(copied) == ["photo one.png", "photo one-2.png"])
    }

    /// A page exported beside its own document keeps the images already in its folder: another image of the same name
    /// gets a name of its own, and nothing is copied over one.
    @Test
    func exportingNeverOverwritesImagesBesideThePage() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("other", to: "other/a.png")
        try folder.write("mine", to: "Trip_files/a.png")
        try folder.write("![x](other/a.png) ![y](Trip_files/a.png)\n", to: "Trip.md")
        let document = MarkdownParser.parse(SourceBuffer(try contents(of: folder.url.appendingPathComponent("Trip.md"))))
        try await HTMLExporter.export(document, title: "Trip", css: "", imagesIn: folder.url, to: folder.url.appendingPathComponent("Trip.html"))
        #expect(try contents(of: folder.url.appendingPathComponent("Trip_files/a.png")) == "mine")
        #expect(try contents(of: folder.url.appendingPathComponent("Trip_files/a-2.png")) == "other")
        let html = try contents(of: folder.url.appendingPathComponent("Trip.html"))
        #expect(html.contains(#"<img src="Trip_files/a-2.png" alt="x">"#) && html.contains(#"<img src="Trip_files/a.png" alt="y">"#))
    }

    /// An image the document already shows from the folder the page's images go in stays as it is, not copied over
    /// itself, which would swap in a new file, parted from its hard links.
    @Test
    func exportingLeavesAnImageAlreadyBesideThePageAsItIs() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        var image = try folder.write("mine", to: "Trip_files/a.png")
        try FileManager.default.linkItem(at: image, to: folder.url.appendingPathComponent("linked.png"))
        var tags = URLResourceValues()
        tags.tagNames = ["Kept"]
        try image.setResourceValues(tags)
        let file = { try FileManager.default.attributesOfItem(atPath: image.path)[.systemFileNumber] as? Int }
        let before = try file()
        try folder.write("![y](Trip_files/a.png)\n", to: "Trip.md")
        let document = MarkdownParser.parse(SourceBuffer(try contents(of: folder.url.appendingPathComponent("Trip.md"))))
        try await HTMLExporter.export(document, title: "Trip", css: "", imagesIn: folder.url, to: folder.url.appendingPathComponent("Trip.html"))
        #expect(try file() == before)
        let read = try URL(fileURLWithPath: image.path).resourceValues(forKeys: [.tagNamesKey, .linkCountKey])
        #expect(read.tagNames == ["Kept"] && read.linkCount == 2)
        #expect(try contents(of: folder.url.appendingPathComponent("Trip.html")).contains(#"<img src="Trip_files/a.png" alt="y">"#))
    }

    /// Only image files are copied: not a device, which would never finish reading, nor a file of another kind a document
    /// names as an image, which mustn't end up in a folder made for sharing.
    @Test
    func exportingCopiesOnlyImageFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("secret", to: "notes/key.txt")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("zero.png").path, withDestinationPath: "/dev/zero")
        try folder.write("![a](/dev/zero) ![b](zero.png) ![c](notes/key.txt)\n", to: "Doc.md")
        let document = MarkdownParser.parse(SourceBuffer(try contents(of: folder.url.appendingPathComponent("Doc.md"))))
        let page = HTMLExporter.page(of: document, title: "Doc", css: "", imagesIn: folder.url, assetsFolder: "Doc_files")
        #expect(page.assets.isEmpty)
        #expect(page.html.contains(#"<img src="/dev/zero" alt="a">"#) && page.html.contains(#"<img src="notes/key.txt" alt="c">"#))
    }

    /// A block is found wherever an edit moved it from where it was looked for: a few places along, or far, past the
    /// blocks looked at one by one; one that's gone isn't.
    @Test
    func aBlockIsFoundWhereverItMoved() {
        let document = MarkdownParser.parse(SourceBuffer((0..<200).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"))
        for (leaf, near) in [(10, 13), (10, 7), (150, 2), (3, 190), (199, 0)] {
            #expect(DocumentOutline.leaf(of: document.leaves[leaf].id, near: near, in: document) == leaf)
        }
        var other = document
        let gone = other.makeBlockID()
        #expect(DocumentOutline.leaf(of: gone, near: 100, in: document) == nil)
    }
}
