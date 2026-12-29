import Foundation
import Testing

@testable import MarkneatKit

extension HTMLConversionTests {
    @Test(arguments: [
        ("<table><caption>Sales by <b>year</b></caption><tbody><tr><th>a</th></tr></tbody></table>", "Sales by **year**\n\n| a |\n| --- |\n"),
        ("<table><caption style=\"font-weight: bold\">Sales</caption><tr><td>a</td></tr></table>", "**Sales**\n\n| a |\n| --- |\n"),
        ("<table><caption>Sales<tr><th>a</th></tr></table>", "Sales\n\n| a |\n| --- |\n"),
        ("<table><caption><i>Sales<colgroup><col></colgroup><thead><tr><th>a</th></tr></thead></table>", "*Sales*\n\n| a |\n| --- |\n"),
        ("<table><caption>Sales<tbody><tr><th>a</th></tr></tbody></table>", "Sales\n\n| a |\n| --- |\n"),
        ("<table><caption>Sales<td>a</td></table>", "Sales\n\n| a |\n| --- |\n"),
        ("<table><caption><h2>Sales</h2><p>By year</p></caption><tr><td>a</td></tr></table>", "## Sales\n\nBy year\n\n| a |\n| --- |\n"),
        ("<table><tr><td>a</td></tr><caption>Sales</caption><tr><td>b</td></tr></table>", "Sales\n\n| a |\n| --- |\n| b |\n"),
        ("<ul><li>x<table><caption>Sales</caption><tr><td>a</td></tr></table></li></ul>", "- x\n\n  Sales\n  | a |\n  | --- |\n"),
        ("<table><caption><table><tr><td>a</td></tr></table></caption><tr><td>b</td></tr></table>", "| a |\n| --- |\n\n| b |\n| --- |\n"),
        ("<table><tr><td>a<table><caption>b</caption><tr><td>c</td></tr></table></td></tr></table>", "| a b c |\n| --- |\n"),
        ("<table><caption>Sales</caption></table><p><b>x</b></p>", "Sales\n\n**x**\n")
    ])
    func importingPutsATablesCaptionBeforeIt(html: String, markdown: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == markdown)
        #expect(DocumentFragment(markdown: markdown).document.leaves.count == fragment.document.leaves.count)
    }
}
