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
}
