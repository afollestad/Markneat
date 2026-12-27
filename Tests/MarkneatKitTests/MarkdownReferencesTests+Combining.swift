import Foundation
import Testing

@testable import MarkneatKit

/// A character that joins the one before it (U+200C between a Persian word and its ending, an emoji's U+FE0F) leaves
/// Markdown's own characters as they are.
struct CombiningCharacterTests {
    @Test(arguments: [
        ("[\u{6A9}](ketab.md)\u{200C}\u{647}\u{627}", "ketab.md"),
        ("[a](<my b.md>)\u{200C}", "my b.md"), ("[a](docs/a(\u{FE0F}b).md)", "docs/a(\u{FE0F}b).md"),
        ("[a](x\\)\u{FE0F}.md)", "x)\u{FE0F}.md"), ("[a]: b.md\r\n", "b.md"), ("<img src=\"b.png\">\u{200C}", "b.png")
    ])
    func aDestinationIsFoundBesideOne(text: String, destination: String) {
        let found = MarkdownReferences.candidates(in: text)
        #expect(found.map { Array($0.destination.utf8) } == [Array(destination.utf8)])
    }

    @Test(arguments: ["[[ketab]]\u{200C}\u{647}\u{627}", "[[ketab#\u{FE0F}a]]"])
    func aWikiLinksTargetIsFoundBesideOne(text: String) {
        #expect(MarkdownReferences.wikiCandidates(in: text).map(\.destination) == ["ketab"])
    }
}
