import Foundation
import Testing

@testable import MarkneatKit

extension HTMLConversionTests {
    @Test(arguments: [
        // As Google Docs writes one, less most of its styles.
        ("""
        <b style="font-weight: normal;"><ul><li dir="ltr" aria-level="1" style="white-space: pre;"><p dir="ltr" role="presentation">\
        <span style="white-space: pre-wrap;">a</span></p></li><ul><li dir="ltr" aria-level="2" style="white-space: pre;">\
        <p dir="ltr" role="presentation"><span style="white-space: pre-wrap;">b</span></p></li></ul></ul></b>
        """, "- a\n  - b\n"),
        ("<ul><li><p>a</p></li><ul><li><p>b</p></li><li><p>c</p></li></ul><li><p>d</p></li></ul>", "- a\n  - b\n  - c\n- d\n"),
        ("<ol><li>a</li><ol><li>b</li><ol><li>c</li></ol><li>d</li></ol><li>e</li></ol>", "1. a\n   1. b\n      1. c\n   2. d\n2. e\n"),
        // Nested in the item, as HTML has it: the same as the next.
        ("<ul><li>a<ol><li>b</li></ol><ul><li>c</li></ul></li></ul>", "- a\n  1. b\n\n  - c\n"),
        ("<ul><li>a</li><ol><li>b</li></ol><ul><li>c</li></ul></ul>", "- a\n  1. b\n\n  - c\n"),
        ("<ul><li><input type=\"checkbox\" checked>a</li><ul><li>b</li></ul></ul>", "- [x] a\n  - b\n"),
        ("<blockquote><ul><li>a</li><ul><li>b</li></ul></ul></blockquote>", "> - a\n>   - b\n"),
        ("<ul><li>a<ul><li>b</li><ul><li>c</li></ul></ul></li></ul>", "- a\n  - b\n    - c\n")
    ])
    func importingNestsAListStraightInsideAnother(html: String, markdown: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == markdown)
    }

    @Test(arguments: [
        ("<ul><ul><li>a</li></ul><li>b</li></ul>", [1, 1]),
        ("<ul><li>a</li><p>between</p><ul><li>b</li></ul></ul>", [1, 0, 1]),
        // In no list, so the item before isn't its own.
        ("<li>a</li><ul><li>b</li></ul>", [1, 1])
    ])
    func importingLeavesOtherListsFlat(html: String, depths: [Int]) throws {
        let document = try #require(HTMLImporter.fragment(from: html)).document
        #expect(document.leaves.map { $0.containers.frames.count } == depths)
    }

    /// An underline someone gave by hand stays.
    @Test(arguments: [
        (#"<p><a href="https://x.dev" style="text-decoration:none;"><span style="text-decoration:underline;">x</span></a></p>"#,
         "[x](https://x.dev)\n"),
        (#"<p><a href="https://x.dev"><u>x</u></a></p>"#, "<u>[x](https://x.dev)</u>\n"),
        (#"<p><span style="text-decoration:underline;">x</span></p>"#, "<u>x</u>\n"),
        (#"<table><tr><td><a href="https://x.dev"><span style="text-decoration:underline;">x</span></a></td></tr></table>"#,
         "| [x](https://x.dev) |\n| --- |\n")
    ])
    func importingLeavesALinksOwnUnderlineOut(html: String, markdown: String) throws {
        let fragment = try #require(HTMLImporter.fragment(from: html))
        #expect(String(utf8: fragment.markdown) == markdown)
    }
}
