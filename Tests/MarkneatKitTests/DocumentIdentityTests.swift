import Foundation
import Testing

@testable import MarkneatKit

/// A reparsed document keeping the identities of the blocks that read the same.
struct DocumentIdentityTests {
    private func parse(_ markdown: String) -> MarkdownDocument {
        MarkdownParser.parse(SourceBuffer(markdown))
    }

    private func ids(_ document: MarkdownDocument) -> [BlockID] {
        document.leaves.map(\.id)
    }

    @Test
    func unchangedBlocksKeepTheirIdentities() {
        let old = parse("# Title\n\nFirst.\n\nSecond.\n\nThird.\n")
        let new = parse("# Title\n\nFirst.\n\nSecond, edited.\n\nInserted.\n\nThird.\n").adoptingIdentities(from: old)
        let before = ids(old)
        let after = ids(new)
        #expect(after[0] == before[0])
        #expect(after[1] == before[1])
        #expect(after[4] == before[3])
        #expect(!before.contains(after[2]))
        #expect(!before.contains(after[3]))
        #expect(Set(after).count == after.count)
    }

    /// Moved blocks match in order: what fits the order kept doesn't fall out of it.
    @Test
    func matchesInOrder() {
        let old = parse("A.\n\nB.\n\nC.\n\nD.\n")
        let new = parse("C.\n\nA.\n\nB.\n\nD.\n").adoptingIdentities(from: old)
        let before = ids(old)
        let after = ids(new)
        #expect(after[1] == before[0])
        #expect(after[2] == before[1])
        #expect(after[3] == before[3])
        #expect(Set(after).count == 4)
    }

    /// A table's rows keep their identities when a list above it grows, which renumbers the table.
    @Test
    func tableRowsSurviveEditsAboveThem() {
        let table = "| a | b |\n|---|---|\n| 1 | 2 |\n"
        let old = parse("- one\n\n" + table)
        let new = parse("- one\n- two\n\n" + table).adoptingIdentities(from: old)
        #expect(Array(ids(new).suffix(3)) == Array(ids(old).suffix(3)))
    }

    /// A paragraph and a code block with the same text each keep their own identity, and new identities stay above
    /// every old one.
    @Test
    func newIdentitiesNeverCollide() {
        var old = parse("Para.\n\n    Para.\n")
        for _ in 0..<50 {
            _ = old.makeIdentifier()
        }
        let new = parse("Para.\n\n    Para.\n\nMore.\n").adoptingIdentities(from: old)
        #expect(ids(new)[0] == ids(old)[0])
        #expect(ids(new)[1] == ids(old)[1])
        let fresh = ids(new)[2]
        #expect(fresh.rawValue >= old.identifierWatermark)
        var next = new
        #expect(next.makeBlockID().rawValue > fresh.rawValue)
    }

    /// The same bytes read as another kind are another block: a paragraph that a delimiter row typed below it makes a
    /// table's header, whose view can't be the paragraph's; a row that's now its table's header, or one whose columns
    /// line up otherwise.
    @Test
    func aBlockReadAsAnotherKindTakesANewIdentity() {
        let paragraph = parse("| a |\n")
        let header = parse("| a |\n| - |\n").adoptingIdentities(from: paragraph)
        #expect(!ids(paragraph).contains(ids(header)[0]))

        let rows = parse("| a |\n| - |\n| - |\n")
        let headerRow = parse("| - |\n| - |\n").adoptingIdentities(from: rows)
        #expect(!ids(rows).contains(ids(headerRow)[0]))

        let unaligned = parse("| a |\n| - |\n| 1 |\n")
        let aligned = parse("| a |\n| :- |\n| 1 |\n").adoptingIdentities(from: unaligned)
        #expect(Set(ids(aligned)).isDisjoint(with: ids(unaligned)))
    }

    /// Unsaved edits have no bytes to compare, so an edited block never takes an identity from the file.
    @Test
    func editedBlocksDontMatch() {
        var old = parse("Kept.\n\nEdited.\n")
        old.replaceContent(at: 1, with: .inline(InlineContent(text: "Edited.")))
        let new = parse("Kept.\n\nEdited.\n").adoptingIdentities(from: old)
        #expect(ids(new)[0] == ids(old)[0])
        #expect(ids(new)[1] != ids(old)[1])
    }
}
