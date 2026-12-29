import Foundation
import Testing

@testable import MarkneatKit

/// HTML blocks as the rendered view shows them (`HTMLDisplay`): the blocks they stand for, aligned, or their source when
/// they hold anything the view doesn't render.
struct HTMLDisplayTests {
    @Test
    func alignmentFollowsTheElementsAroundEachBlock() throws {
        let display = try #require(HTMLDisplay(html: """
        <h1 align="center">Markneat</h1>
        <div style="text-align: right"><p>Right <b>bold</b></p><ul><li>item</li></ul></div>
        <p>Plain</p>
        """))
        let kinds = display.document.leaves.map(\.kind)
        #expect(kinds == [.heading(level: 1, style: .atx(closed: false)), .paragraph, .paragraph, .paragraph])
        #expect(display.alignments == [.center, .right, .right, .natural])
        #expect(display.document.leaves[2].containers.listItem != nil)
        guard case .inline(let right) = display.document.content(at: 1) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(right.text == "Right bold")
        #expect(right.spans.map(\.style) == [.strong(.asterisk)])
    }

    @Test
    func textThatKeepsItsLinesShowsAsParagraphs() throws {
        let display = try #require(HTMLDisplay(html: "<div style=\"white-space: pre-wrap\">\n<p>a\nb</p>\n<p>c</p>\n</div>"))
        #expect(display.document.leaves.map(\.kind) == [.paragraph, .paragraph])
        #expect(display.document.content(at: 0).asInline.text == "a\u{2028}b")
    }

    /// Anything the view wouldn't show leaves the block as its source: a comment, a script, a tag it doesn't render, or
    /// no tags at all.
    @Test(arguments: [
        "<!-- markdownlint-disable -->",
        "<p>Hi</p><script>run()</script>",
        "<table><tr><td>a</td></tr></table>",
        "<details><summary>More</summary>Hidden</details>",
        "just text"
    ])
    func htmlTheViewDoesntRenderShowsAsSource(html: String) {
        #expect(HTMLDisplay(html: html) == nil)
    }

    /// `start` and `end` take their sides from the direction `dir` gives, as does a block nothing aligns (CSS's initial
    /// `start`); `dir="auto"` takes each block's from its text. Values carry `!important` or a browser's prefix.
    @Test(arguments: [
        (#"<p align="start">a</p><p align="end">b</p><p>c</p>"#, [HTMLDisplay.Alignment.left, .right, .natural]),
        (
            #"<div dir="rtl"><p align="end">א</p><p>ב</p><p style="text-align: start">c</p><p dir="ltr">d</p></div>"#,
            [.left, .right, .right, .natural]
        ),
        (#"<p dir="auto">שלום</p><p dir="auto">hello</p><p dir="auto" align="end">123 مرحبا</p>"#, [.right, .natural, .left]),
        (#"<div style="direction: rtl" dir="ltr"><p align="start">x</p></div>"#, [.right]),
        (#"<p style="text-align: center !important">a</p><p style="text-align:-webkit-right">b</p>"#, [.center, .right]),
        // Digits have no direction of their own (Arabic-Indic ones too); a direction mark does.
        (#"<p dir="auto">٣ apples</p><p dir="auto">\#u{200F}123</p>"#, [.natural, .right]),
        (#"<div style="direction: rtl !important"><p align="end">x</p></div>"#, [.left])
    ])
    func alignmentTakesItsSideFromTheDirection(html: String, expected: [HTMLDisplay.Alignment]) throws {
        let display = try #require(HTMLDisplay(html: html))
        #expect(display.alignments == expected)
    }

    /// Each block runs the way the `dir` or `direction` around it says (`auto`, its text's way), or as nothing says.
    @Test
    func directionFollowsTheElementsAroundEachBlock() throws {
        let html = #"<div dir="rtl"><p>א</p><p dir="ltr">b</p><p dir="auto">c</p><p dir="auto">ד</p></div><p>e</p>"#
        let display = try #require(HTMLDisplay(html: html))
        #expect(display.directions == [.rightToLeft, .leftToRight, .leftToRight, .rightToLeft, .natural])
    }

    /// A README's centered logo: the `<picture>`'s `<img>` shows, sized as written, and the `<source>` for dark mode
    /// doesn't add a second.
    @Test
    func centeredPictureShowsItsImage() throws {
        let html = """
        <p align="center"><picture><source srcset="dark.png" media="(prefers-color-scheme: dark)">\
        <img src="light.png" alt="Logo" width="96" height="96"></picture></p>
        """
        let display = try #require(HTMLDisplay(html: html))
        #expect(display.alignments == [.center])
        guard case .inline(let content) = display.document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.isLoneImage)
        #expect(content.image(at: 0) == ImageSpec(source: "light.png", alt: "Logo", width: 96, height: 96))
    }

    @Test(arguments: [
        "<p>Hi</p>\u{600}<SCRIPT>a</SCRIPT>", "<p>Hi</p>\u{600}<!-- a -->", "<p>Hi</p><script\u{200C}>a</script>", "<p>Hi</p><!\u{301} a >",
        "<p>Hi</p><?\u{200D} a >"
    ])
    func hiddenMarkupBesideACombiningCharacterShowsAsSource(html: String) {
        #expect(HTMLDisplay(html: html) == nil)
    }

    @Test
    func imagesAreRewrittenInAStringFromFoundation() {
        let html = "<p>" + String(repeating: "é–“”", count: 40) + "<img src=\"a.png\"> x</p>"
        let units = Array(html.utf16)
        let bridged = NSString(characters: units, length: units.count) as String
        #expect(HTMLRenderer.rewritingImages(in: bridged) { "assets/" + $0 } == html.replacing("a.png", with: "assets/a.png"))
    }
}
