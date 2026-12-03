import Foundation
import MarkneatTestSupport
import Testing

@testable import MarkneatKit

/// A note as Quick Look shows it: an exported page's HTML and style, its images from disk attached, nothing loaded from
/// the web, and only the beginning of a large note.
struct PreviewPageTests {
    private static let look = ExportStyle.Look(AppSettings(), accent: .fallback)

    private static func page(of markdown: String, imagesIn directory: URL? = nil, isTruncated: Bool = false) -> PreviewPage {
        PreviewPage.page(of: MarkdownParser.parse(SourceBuffer(markdown)), title: "Trip", look: look, imagesIn: directory, isTruncated: isTruncated)
    }

    /// Web images lose their addresses, in HTML blocks too, and the page states no policy: Quick Look ignores one, so
    /// nothing may rest on it.
    @Test
    func previewsLoadNothingFromTheWeb() {
        let page = Self.page(of: """
        ![web](https://example.com/x.png) ![odd](ftp://example.com/y.png)

        <p><img src="http://example.com/z.png" width="20"></p>

        """)
        #expect(page.html.contains(#"<img src="" alt="web">"#) && page.html.contains(#"<img src="" alt="odd">"#))
        #expect(page.html.contains(#"<p><img src="" alt="" width="20"></p>"#))
        #expect(!page.html.contains("x.png") && !page.html.contains("y.png") && !page.html.contains("z.png"))
        #expect(!page.html.contains("Content-Security-Policy"))
        #expect(page.attachments.isEmpty)
    }

    /// None of a note's own markup reaches the page: an HTML block shows as the editor shows it, rendered where its
    /// tags are ones the editor renders and as its source otherwise, so no element of it can run or load anything.
    @Test(arguments: [
        #"<script src="https://example.com/s.js"></script>"#,
        "<script>fetch('https://example.com/')</script>",
        #"<iframe src="https://example.com/"></iframe>"#,
        #"<link rel="stylesheet" href="https://example.com/s.css">"#,
        #"<style>@import url("https://example.com/s.css");</style>"#,
        #"<meta http-equiv="refresh" content="0; url=https://example.com/">"#,
        #"<base href="https://example.com/">"#,
        #"<img src="x" onerror="fetch('https://example.com/')">"#,
        #"<p onclick="fetch('https://example.com/')" style="background: url(https://example.com/x.png)">Text</p>"#,
        #"<img src="a.png" srcset="https://example.com/b.png 2x">"#,
        #"<div><video src="https://example.com/v.mp4" autoplay></video></div>"#,
        #"<table><tr><td background="https://example.com/x.png">Cell</td></tr></table>"#,
        "<!-- a comment -->\n<p>Text</p>"
    ])
    func previewsWriteNoneOfANotesMarkup(html: String) throws {
        let page = Self.page(of: "Before\n\n\(html)\n\nAfter\n")
        let body = try #require(page.html.components(separatedBy: "<main>\n").last)
        // Source shown as text has its every `<` escaped, so each one left opens an element the renderer wrote: only
        // these, none with an address but an attachment's or a handler.
        let written = /<\/?(p|pre|main|body|html)>|<p( dir="(ltr|rtl)")?( style="text-align: (left|center|right)")?>/
        let image = /<img src="(cid:image[0-9]+)?" alt="[^"<>]*"( width="[0-9]+")?( height="[0-9]+")?>/
        for tag in body.matches(of: /<[^>]*>?/).map(\.output) {
            #expect(tag.wholeMatch(of: written) != nil || tag.wholeMatch(of: image) != nil, "\(tag)")
        }
        #expect(body.contains("<p>Before</p>") && body.contains("<p>After</p>"))
    }

    /// HTML the editor renders shows rendered, laid out as its tags say; HTML it shows as source shows as source.
    @Test
    func previewsShowHTMLBlocksAsTheEditorDoes() {
        let page = Self.page(of: """
        <h2 align="center">Title</h2>

        <p dir="rtl">Text with <b>bold</b> and a <a href="https://example.com/">link</a></p>

        <details><summary>More</summary></details>

        """)
        #expect(page.html.contains(#"<h2 style="text-align: center">Title</h2>"#))
        #expect(page.html.contains(#"<a href="https://example.com/">link</a>"#) && page.html.contains("<strong>bold</strong>"))
        #expect(page.html.contains(#"<p dir="rtl" style="text-align: right">"#))
        #expect(page.html.contains("<pre>&lt;details&gt;&lt;summary&gt;More&lt;/summary&gt;&lt;/details&gt;</pre>"))
        let list = Self.page(of: "<ul><li align=\"center\">One</li><li>Two</li></ul>\n")
        #expect(list.html.contains("<li><div style=\"text-align: center\">One</div>\n</li>\n<li>Two\n</li>"))
    }

    /// A link leads only to the web or mail; any other address, a script's among them, leaves its text standing alone.
    @Test
    func previewsLinkOnlyToTheWebAndMail() {
        let page = Self.page(of: """
        [web](https://example.com/a) [mail](mailto:a@example.com) [script](javascript:alert(1)) [Script](JavaScript:alert(1))
        [file](file:///etc/hosts) [note](other.md) [anchor](#end) [app](x-app://open) [data](data:text/html,x) <vbscript:x>

        <p><a href="javascript:alert(1)">in HTML</a></p>

        """)
        #expect(page.html.contains(#"<a href="https://example.com/a">web</a>"#))
        #expect(page.html.contains(#"<a href="mailto:a@example.com">mail</a>"#))
        #expect(page.html.components(separatedBy: "<a ").count == 3)
        for text in ["script", "Script", "file", "note", "anchor", "app", "data", "vbscript:x", "in HTML"] {
            #expect(page.html.contains(text))
        }
        #expect(!page.html.contains("href=\"j") && !page.html.contains("href=\"J"))
    }

    /// Each image file is attached once and named by `cid:` wherever it shows, an HTML block's too; inline data stays,
    /// and a missing file, or one that's no image, shows its alternative text.
    @Test
    func previewsAttachTheirImagesOnce() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let photo = try folder.write("png", to: "Notes/assets/photo one.png")
        let map = try folder.write("jpeg", to: "Notes/map.jpg")
        try folder.write("secret", to: "Notes/key.txt")
        let page = Self.page(of: """
        ![a](assets/photo%20one.png) ![b](map.jpg) ![again](assets/photo%20one.png)

        ![gone](missing.png) ![key](key.txt) ![inline](data:image/png;base64,AAAA)

        <p><img src="map.jpg" width="20"></p>

        """, imagesIn: folder.url.appendingPathComponent("Notes"))
        #expect(page.html.contains(#"<img src="cid:image1" alt="a">"#) && page.html.contains(#"<img src="cid:image1" alt="again">"#))
        #expect(page.html.contains(#"<img src="cid:image2" alt="b">"#) && page.html.contains(#"<img src="cid:image2" alt="" width="20">"#))
        #expect(page.html.contains(#"<img src="" alt="gone">"#) && page.html.contains(#"<img src="" alt="key">"#))
        #expect(page.html.contains(#"<img src="data:image/png;base64,AAAA" alt="inline">"#))
        #expect(page.attachments.map(\.identifier) == ["image1", "image2"])
        #expect(page.attachments.map(\.file.standardizedFileURL) == [photo.standardizedFileURL, map.standardizedFileURL])
    }

    /// An image past the size one may be, or past what all of them may come to, shows its alternative text, and a
    /// smaller one after it is still attached.
    @Test
    func previewsLeaveOutImagesPastTheirBudget() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write(String(repeating: "x", count: 40), to: "huge.png")
        try folder.write(String(repeating: "x", count: 20), to: "first.png")
        try folder.write(String(repeating: "x", count: 20), to: "second.png")
        try folder.write(String(repeating: "x", count: 5), to: "small.png")
        let document = MarkdownParser.parse(SourceBuffer("![h](huge.png) ![1](first.png) ![2](second.png) ![s](small.png) ![1](first.png)\n"))
        let page = PreviewPage.page(
            of: document, title: "Trip", look: Self.look, imagesIn: folder.url, isTruncated: false, maxImageBytes: 30, maxTotalImageBytes: 30
        )
        #expect(page.html.contains(#"<img src="" alt="h">"#) && page.html.contains(#"<img src="" alt="2">"#))
        #expect(page.html.components(separatedBy: #"<img src="cid:image1" alt="1">"#).count == 3)
        #expect(page.html.contains(#"<img src="cid:image2" alt="s">"#))
        #expect(page.attachments.map(\.file.lastPathComponent) == ["first.png", "small.png"])
    }

    /// The page is an exported page's: titled, styled in the look given, front matter left out, with no line about
    /// more to come unless the note was cut.
    @Test
    func previewsAreExportedPagesInTheirLook() {
        let page = Self.page(of: "---\ntitle: Kyoto\n---\n\n# Kyoto & Nara\n")
        #expect(page.html.hasPrefix("<!DOCTYPE html>\n<html>\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\""))
        #expect(page.html.contains("<title>Trip</title>") && page.html.contains("<h1>Kyoto &amp; Nara</h1>"))
        #expect(page.html.contains("--accent: #c22232;") && page.html.contains("font-size: 15px;"))
        #expect(!page.html.contains("title: Kyoto"))
        #expect(!page.isTruncated && !page.html.contains("<p class=\"preview-truncated\">"))
        let cut = Self.page(of: "# Kyoto\n", isTruncated: true)
        #expect(cut.isTruncated)
        #expect(cut.html.contains("<h1>Kyoto</h1>\n<p class=\"preview-truncated\">This preview shows the beginning of the note.</p>\n</main>"))
    }

    /// A file within the limit is shown whole; a longer one is cut back to its last whole line.
    @Test
    func aLongNoteIsCutAtALineEnd() {
        let whole = Data("one\ntwo".utf8)
        #expect(PreviewPage.start(of: whole, limit: 7) == (whole, false))
        #expect(PreviewPage.start(of: Data("one\ntwo\nthree".utf8), limit: 9) == (Data("one\ntwo\n".utf8), true))
        #expect(PreviewPage.start(of: Data("one\r\ntwo".utf8), limit: 6) == (Data("one\r\n".utf8), true))
    }

    /// With no line end before the limit, the cut never splits a character: what's left still reads as UTF-8.
    @Test(arguments: 1...9)
    func aLongLineIsCutAtAWholeCharacter(limit: Int) throws {
        let cut = PreviewPage.start(of: Data("aé漢😀b".utf8), limit: limit)
        #expect(cut.isCut && cut.data.count <= limit)
        let text = try #require(String(validating: [UInt8](cut.data), as: UTF8.self))
        #expect("aé漢😀b".hasPrefix(text))
    }

    /// UTF-16 is cut between its two-byte units: at its last line end, or with none, before a lone leading surrogate.
    @Test(arguments: [true, false])
    func aLongUTF16NoteIsCutAtAWholeUnit(bigEndian: Bool) throws {
        let encoding = TextEncoding.utf16(bigEndian: bigEndian)
        let lines = try #require(encoding.encode(Array("ab\ncd\nef".utf8)))
        // The mark, then `ab\ncd\n` is 14 bytes; 15 and 16 end inside the last line.
        for limit in [15, 16] {
            let cut = PreviewPage.start(of: lines, limit: limit)
            #expect(cut.isCut)
            #expect(try TextDecoder.decode(cut.data).utf8 == Array("ab\ncd\n".utf8))
        }
        let emoji = try #require(encoding.encode(Array("a😀b".utf8)))
        // The mark, `a`, and the emoji's leading surrogate is 6 bytes.
        for limit in [6, 7] {
            #expect(try TextDecoder.decode(PreviewPage.start(of: emoji, limit: limit).data).utf8 == Array("a".utf8))
        }
    }

    /// A note read from disk takes its title and its images' folder from where it is, and past the limit shows only
    /// its beginning, saying so.
    @Test
    func loadingReadsOnlyANotesBeginning() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("png", to: "Notes/photo.png")
        let short = try folder.write("# Kyoto\n\n![a](photo.png)\n", to: "Notes/Trip & plans.md")
        let page = try PreviewPage.load(short, look: Self.look)
        #expect(page.html.contains("<title>Trip &amp; plans</title>") && page.html.contains(#"<img src="cid:image1" alt="a">"#))
        #expect(!page.isTruncated && page.attachments.map(\.file.lastPathComponent) == ["photo.png"])

        let line = "A line of the note, some sixty bytes long with its line end.\n"
        let count = PreviewPage.sourceLimit / line.utf8.count + 10
        let long = try folder.write("# Start\n\n" + String(repeating: line, count: count) + "\nThe very end\n", to: "Notes/Long.md")
        let cut = try PreviewPage.load(long, look: Self.look)
        #expect(cut.isTruncated && cut.html.contains("<h1>Start</h1>") && !cut.html.contains("The very end"))
        #expect(cut.html.contains("<p class=\"preview-truncated\">"))
        #expect(cut.html.utf8.count < PreviewPage.sourceLimit + 16 * 1_024)
    }

    /// A file that isn't text has no preview of Markneat's; Quick Look falls back to its own.
    @Test
    func aBinaryFileHasNoPreview() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = folder.url.appendingPathComponent("image.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00, 0x01]).write(to: file)
        #expect(throws: MarkdownFileError.binary) {
            try PreviewPage.load(file, look: Self.look)
        }
    }
}
