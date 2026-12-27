import Foundation
import Testing

@testable import MarkneatKit

/// A bare link following text pasted into it or at its end, as it follows typing (`InlineContent.followingPaste(_:)`).
extension DocumentEditTests {
    /// Plain text pasted inside or at the end of a bare link follows it as typing would, as GFM reads the text: not the old
    /// address over the text before the paste, the paste plain after it. Written in `<…>`, as an edited one is.
    @Test(arguments: [
        (45, 48, "456", "Fixed in <https://jira.example.com/browse/ABC-456> today\n"),
        (48, 48, "/edit", "Fixed in <https://jira.example.com/browse/ABC-123/edit> today\n"),
        // Past sentence punctuation, as keys typed after a bare link reach.
        (48, 48, ".x", "Fixed in <https://jira.example.com/browse/ABC-123.x> today\n"),
        (48, 48, "_x", "Fixed in <https://jira.example.com/browse/ABC-123_x> today\n"),
        // A style at its first blank (a line's break) can't join the link: what comes before it does.
        (45, 48, "456\nmore", "Fixed in <https://jira.example.com/browse/ABC-456>\nmore today\n"),
        // Inside it, both halves are one link again, which follows the whole text.
        (41, 41, "v2/", "Fixed in <https://jira.example.com/browse/v2/ABC-123> today\n")
    ])
    func aPasteInsideABareLinkFollowsIt(start: Int, end: Int, pasted: String, expected: String) {
        var document = MarkdownParser.parse(SourceBuffer("Fixed in https://jira.example.com/browse/ABC-123 today\n"))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: start), to: DocumentPosition(index: 0, offset: end))
        let pastedEnd = document.paste(DocumentFragment(markdown: pasted), at: caret)
        #expect(pastedEnd == DocumentPosition(index: 0, offset: start + pasted.utf16.count))
        #expect(written(document) == expected)
        #expect(readsBack(document))
    }

    /// Blocks pasted over the end of a bare link: it follows the text the first one joins to it, which a save, finding
    /// text after the link rather than the block's end, wouldn't settle.
    @Test
    func aPasteOfBlocksFollowsTheLinkItsFirstJoins() {
        var document = MarkdownParser.parse(SourceBuffer("Fixed in https://jira.example.com/browse/ABC-123 today\n"))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: 45), to: DocumentPosition(index: 0, offset: 48))
        let end = document.paste(DocumentFragment(markdown: "456\n\nmore"), at: caret)
        #expect(end == DocumentPosition(index: 1, offset: 4))
        #expect(written(document) == "Fixed in <https://jira.example.com/browse/ABC-456>\n\nmore today\n")
        #expect(readsBack(document))
    }

    /// A bare link's end cut and pasted back, in one block or with more after it, comes back as it was: the copy holds
    /// it as an inline link (its text no address), which leaves the link before it at the address it had.
    @Test(arguments: [DocumentPosition(index: 0, offset: 48), DocumentPosition(index: 1, offset: 2)])
    func aLinksEndCutAndPastedBackKeepsItsAddress(to end: DocumentPosition) {
        var document = MarkdownParser.parse(SourceBuffer("Fixed in https://jira.example.com/browse/ABC-123 today\n\nNext\n"))
        let start = DocumentPosition(index: 0, offset: 45)
        let copied = DocumentFragment(markdown: String(utf8: document.fragment(from: start, to: end).markdown))
        let caret = document.delete(from: start, to: end)
        _ = document.paste(copied, at: caret)
        let links = document.content(at: 0).asInline.spans.filter { $0.style.linkDestination != nil }
        #expect(links.map(\.range) == [9..<45, 45..<48])
        #expect(links.compactMap(\.style.linkDestination) == Array(repeating: "https://jira.example.com/browse/ABC-123", count: 2))
        #expect(readsBack(document))
    }

    /// Text typing kept apart from a link's end (a possessive, a `)` closing a parenthesis, text past punctuation after
    /// one in `<…>`), cut and pasted back, stays apart, though GFM would read it into the link: typed a key at a time,
    /// it joins nothing.
    @Test(arguments: [
        ("See <https://github.com>'s docs\n", 4..<22, 22..<24),
        ("(see <https://github.com>)'s docs\n", 5..<23, 23..<26),
        ("See <https://github.com>,foo docs\n", 4..<22, 22..<26)
    ])
    func textKeptApartFromALinksEndCutAndPastedBackStaysApart(source: String, link: Range<Int>, cut: Range<Int>) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let start = DocumentPosition(index: 0, offset: cut.lowerBound)
        let end = DocumentPosition(index: 0, offset: cut.upperBound)
        let copied = DocumentFragment(markdown: String(utf8: document.fragment(from: start, to: end).markdown))
        _ = document.paste(copied, at: document.delete(from: start, to: end))
        let links = document.content(at: 0).asInline.spans.filter { $0.style.linkDestination != nil }
        #expect(links.map(\.range) == [link])
        #expect(links.compactMap(\.style.linkDestination) == ["https://github.com"])
        #expect(written(document) == source)
    }

    /// A paste over a bare link's end goes on as its end, whatever it starts with, as keys typed over the selection
    /// would: `'d` over `'s` in `…/it's` links `…/it'd`.
    @Test
    func aPasteOverALinksEndGoesOnAsItsEnd() {
        var document = MarkdownParser.parse(SourceBuffer("See https://example.com/it's now\n"))
        let caret = document.delete(from: DocumentPosition(index: 0, offset: 26), to: DocumentPosition(index: 0, offset: 28))
        _ = document.paste(DocumentFragment(markdown: "'d"), at: caret)
        #expect(written(document) == "See <https://example.com/it'd> now\n")
        #expect(readsBack(document))
    }

    /// A bare link's start cut and pasted back comes back as it was: the rest of it, which the copy's inline link only
    /// ends against, keeps the address it had, though its own text shows another (`doe@example.com`).
    @Test(arguments: [
        ("Mail john.doe@example.com now\n", 5..<10),
        ("Mail john.doe@example.com now\n", 0..<10),
        ("See https://a.com/https://b.com now\n", 4..<18)
    ])
    func aLinksStartCutAndPastedBackKeepsItsAddress(source: String, cut: Range<Int>) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let original = document.content(at: 0).asInline
        let start = DocumentPosition(index: 0, offset: cut.lowerBound)
        let end = DocumentPosition(index: 0, offset: cut.upperBound)
        let copied = DocumentFragment(markdown: String(utf8: document.fragment(from: start, to: end).markdown))
        _ = document.paste(copied, at: document.delete(from: start, to: end))
        let content = document.content(at: 0).asInline
        #expect(content.text == original.text)
        let destinations = Set(content.spans.compactMap(\.style.linkDestination))
        #expect(destinations == Set(original.spans.compactMap(\.style.linkDestination)))
        #expect(readsBack(document))
    }

    /// Text pasted between two halves of one bare link that leaves no one address over them (styled, or holding a
    /// blank), or between two bare links a deletion just made one, leaves each half at the address it had.
    @Test(arguments: [
        ("Fixed in https://jira.example.com/browse/ABC-123 today\n", 41..<41, "**v2/**", [9..<41, 44..<51],
         "https://jira.example.com/browse/ABC-123"),
        ("Fixed in https://jira.example.com/browse/ABC-123 today\n", 41..<41, "a b", [9..<41, 44..<51],
         "https://jira.example.com/browse/ABC-123"),
        ("See https://a.com or https://a.com today\n", 17..<21, "x y", [4..<17, 20..<33], "https://a.com")
    ])
    func aPasteBetweenALinksHalvesLeavesThem(source: String, deleted: Range<Int>, pasted: String, halves: [Range<Int>], address: String) {
        var document = MarkdownParser.parse(SourceBuffer(source))
        let from = DocumentPosition(index: 0, offset: deleted.lowerBound)
        let caret = document.delete(from: from, to: DocumentPosition(index: 0, offset: deleted.upperBound))
        _ = document.paste(DocumentFragment(markdown: pasted), at: caret)
        let links = document.content(at: 0).asInline.spans.filter { $0.style.linkDestination != nil }
        #expect(links.map(\.range) == halves)
        #expect(links.compactMap(\.style.linkDestination) == [address, address])
        #expect(readsBack(document))
    }
}

private extension InlineStyle {
    var linkDestination: String? {
        if case .link(let link) = self {
            return link.destination
        }
        return nil
    }
}
