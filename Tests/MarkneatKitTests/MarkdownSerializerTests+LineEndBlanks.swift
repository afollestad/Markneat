import Foundation
import Testing

@testable import MarkneatKit

/// Blanks an edit leaves where Markdown holds none (`MarkdownSerializer+LineEndBlanks.swift`), which the file reads back
/// without.
extension MarkdownSerializerTests {
    /// A block written without such blanks measures as the file reads it: find's text (`DocumentText`) is the file's,
    /// with no stray space where the blank was, and every block after it starts where the file's does.
    @Test(arguments: [
        // Before a soft break, after one, at a paragraph's start, a heading's end, a cell's end, and around a hard break.
        ("abc\ndef ghi\n\nNext.\n", 0, 3, " "), ("abc\ndef\n\nNext.\n", 0, 4, " "), ("abc\n\nNext.\n", 0, 0, " "),
        ("# Title\n\nNext.\n", 0, 5, " "), ("| a | b |\n| - | - |\n| c | d |\n\nNext.\n", 2, 1, " "),
        ("abc\\\ndef\n\nNext.\n", 0, 4, " "), ("abc\\\ndef\n\nNext.\n", 0, 3, " ")
    ])
    func aBlockWrittenWithoutBlanksMeasuresAsItReadsBack(_ markdown: String, leaf: Int, offset: Int, typed: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let typedIn = document.replaceText(in: offset..<offset, ofLeaf: leaf, with: typed)
        try #require(typedIn)
        let serialized = MarkdownSerializer.serialize(document)
        try #require(!serialized.isReparsed)
        let read = DocumentText(MarkdownParser.parse(SourceBuffer(bytes: serialized.bytes)))
        let written = DocumentText(serialized.document)
        #expect(written.length == read.length)
        for index in serialized.document.leaves.indices {
            #expect(written.text(ofLeaf: index) == read.text(ofLeaf: index), "leaf \(index)")
        }
    }
}
