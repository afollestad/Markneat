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

    /// A table keeps its own identity too (what the editor keeps by table goes with it), and a table it can't take one
    /// from gets one no other has: a parse numbers tables from the same start, so a new table above could otherwise take
    /// the number the one below kept.
    @Test
    func tablesKeepTheirIdentities() throws {
        let table = "| a | b |\n|---|---|\n| 1 | 2 |\n"
        let old = parse("- one\n\n" + table)
        let grown = parse("- one\n- two\n\n" + table).adoptingIdentities(from: old)
        #expect(tables(grown) == tables(old))

        let added = parse("| x |\n| - |\n\n" + table).adoptingIdentities(from: old)
        let ids = tables(added)
        #expect(ids.count == 2 && ids[1] == tables(old)[0])
        #expect(ids[0] >= old.identifierWatermark)
    }

    /// A save the file reads otherwise reads it again, its tables keeping their identities as its blocks do.
    @Test
    func aTableKeepsItsIdentityThroughASaveReadAgain() throws {
        var document = parse("- item\n\nSee <span title=\"&amp;\">x</span> now.\n\n| a |\n| - |\n| 1 |\n")
        let before = tables(document)
        document.removeLeaves(0..<1)
        let content = try #require(document.content(at: 0).inline)
        let entity = try #require(content.text.range(of: "&amp;")).lowerBound.utf16Offset(in: content.text)
        // The title's closing quote: the file reads the tag as text.
        document.replaceContent(at: 0, with: .inline(content.replacing((entity + 5)..<(entity + 6), with: "")))
        let saved = MarkdownSerializer.serialize(document)
        #expect(saved.isReparsed)
        #expect(tables(saved.document) == before)
    }

    /// Each table's identity, in order.
    private func tables(_ document: MarkdownDocument) -> [UInt64] {
        var ids: [UInt64] = []
        for leaf in document.leaves {
            if case .tableRow(let row) = leaf.kind, ids.last != row.table.id {
                ids.append(row.table.id)
            }
        }
        return ids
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
