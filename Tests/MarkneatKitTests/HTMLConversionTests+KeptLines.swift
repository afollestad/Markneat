import Foundation
import Testing

@testable import MarkneatKit

extension HTMLConversionTests {
    @Test(arguments: [
        // As Chrome writes a copy, less most of its styles.
        ("""
        <p class="w" style="white-space: pre-wrap; font-weight: 400;">First <b>bold</b> line
        second   line</p><p class="w" style="white-space: pre-wrap; font-weight: 400;">Next paragraph</p>
        """, "First **bold** line\\\nsecond line\n\nNext paragraph\n"),
        ("<span style=\"white-space: pre-wrap; float: none;\">One <b>line</b>\ntwo</span>", "One **line**\\\ntwo\n"),
        ("<ul><li style=\"white-space: pre-wrap;\">one\nmore</li><li>two\nmore</li></ul>", "- one\\\n  more\n- two more\n"),
        ("<p style=\"white-space: pre-line\">a\n   b</p><p style=\"white-space: break-spaces !important\"><i>c</i>\r\nd</p>", "a\\\nb\n\n*c*\\\nd\n"),
        // The source's own line breaks between blocks make no lines.
        ("<div style=\"white-space: pre-wrap\">\n<h1>a</h1>\n<p>b\nc</p>\n</div>\n<p>d\ne</p>", "# a\n\nb\\\nc\n\nd e\n"),
        ("<div style=\"white-space: pre-wrap\">a\nb<p style=\"white-space: normal\"><b>c</b>\nd</p>e\nf</div>", "a\\\nb\n\n**c** d\n\ne\\\nf\n"),
        ("<span style=\"white-space: pre\"><b>a</b>\nb</span>", "**a**\\\nb\n"),
        ("<div style=\"white-space: pre-wrap\"><span style=\"white-space: inherit\"><b>a</b>\nb</span></div>", "**a**\\\nb\n"),
        // A tag's break is styling; a line ending's isn't.
        ("<p style=\"white-space: pre-wrap\">a\nb<br>c</p>", "a\\\nb\\\nc\n"),
        ("<table><tr><td style=\"white-space: pre-wrap\">a\nb</td></tr></table>", "| a b |\n| --- |\n")
    ])
    func importingKeepsTheLinesOfWrappedText(html: String, markdown: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == markdown)
    }

    @Test(arguments: [
        "<p style=\"white-space: pre-wrap\"># Heading \n\n- item</p>", "<span style=\"white-space: pre-wrap\">- a\n- b\n</span>"
    ])
    func importingWrappedPlainTextDefersToThePlainText(html: String) {
        #expect(HTMLImporter.fragment(from: html) == nil)
    }
}
