import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What a follow finds of a note's wiki links (`LinkFollower.WikiHistory`) and a later follow of the item leaves: taken
/// links counted, kept while read, said where they may lead amiss, and carried through an undo to its redo.
extension LinkFollowerTests {
    /// A look-alike in code isn't a link a move took, so the one the move wrote beside it follows back on undo; and a
    /// link said as its name came to lead to the item alone stays as it was on undo, unsaid as it leads there among
    /// others again, and is said again on redo.
    @Test
    func takenLinksAreCountedAmongTheLinksANoteReads() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let note = try workspace.write("[[Kyoto Trip]] `[[Kyoto]]`\n", to: "Note.md")
        let old = try workspace.write("# T\n", to: "Kyoto Trip.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let outcome = LinkFollower.follow(from: old, to: new, in: [note], carried: false, rewrites: nil, root: workspace.url)
        try Data((try contents(of: note) + "More\n").utf8).write(to: note)
        try FileManager.default.moveItem(at: new, to: old)
        let unrestored = LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil, root: workspace.url)
        #expect(unrestored.isEmpty)
        #expect(try contents(of: note) == "[[Kyoto Trip]] `[[Kyoto]]`\nMore\n")

        let ambiguous = try TemporaryFolder()
        defer { ambiguous.cleanUp() }
        try ambiguous.write("# K\n", to: "Trips/Kyoto.md")
        let inbox = try ambiguous.write("# I\n", to: "Inbox/Kyoto.md")
        let index = try ambiguous.write("[[Kyoto]] [k](Inbox/Kyoto.md)\n", to: "Index.md")
        let landed = ambiguous.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: inbox, to: landed)
        let moved = LinkFollower.follow(from: inbox, to: landed, in: [index], carried: false, rewrites: nil, root: ambiguous.url)
        #expect(moved.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        try Data((try contents(of: index) + "More\n").utf8).write(to: index)
        try FileManager.default.moveItem(at: landed, to: inbox)
        let undone = LinkFollower.undoing(moved.followed, from: inbox, to: landed, rewrites: nil, root: ambiguous.url)
        // Among others again, as before the move, unsaid.
        #expect(undone.unrestored.isEmpty)
        #expect(try contents(of: index) == "[[Kyoto]] [k](Inbox/Kyoto.md)\nMore\n")
        // Redone, it leads to the item alone, as written, and is said, as the move first said it.
        try FileManager.default.moveItem(at: inbox, to: landed)
        let redone = LinkFollower.follow(
            from: inbox, to: landed, in: [index], carried: false, rewrites: nil, root: ambiguous.url, leaving: undone.histories
        )
        #expect(redone.unrewritten.map(\.lastPathComponent) == ["Index.md"])
    }

    /// An undo's follow back finds what a redo's follow leaves (`undoing`): a link written since, for another file, that
    /// the undo took for the item, and the one it put back by the same name, are said, not rewritten, as the rename is
    /// redone.
    @Test
    func aRedoLeavesWhatItsUndoFoundTaken() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let old = try workspace.write("# R\n", to: "Kyoto.md")
        let index = try workspace.write("[[Kyoto]] [m](Kyoto.md)\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("Kyoto Trip.md")
        try FileManager.default.moveItem(at: old, to: new)
        let renamed = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Kyoto Trip]] [m](Kyoto%20Trip.md)\n")
        try Data("[[Kyoto Trip]] [m](Kyoto%20Trip.md) [[Kyoto]]\n".utf8).write(to: index)
        try FileManager.default.moveItem(at: new, to: old)
        let undone = LinkFollower.undoing(renamed.followed, from: old, to: new, rewrites: nil, root: workspace.url)
        #expect(undone.unrestored.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]] [m](Kyoto.md) [[Kyoto]]\n")

        try FileManager.default.moveItem(at: old, to: new)
        let redone = LinkFollower.follow(
            from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: undone.histories
        )
        #expect(redone.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]] [m](Kyoto%20Trip.md) [[Kyoto]]\n")
    }

    /// A link written by a taken name after the capture, which may be meant for the renamed note, makes the next name's
    /// follow say the note rather than leave both.
    @Test
    func aTakenNameWrittenAgainIsSaid() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Kyoto]]\n", to: "Index.md")
        let old = try workspace.write("# J\n", to: "Japan.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let captured = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(captured.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        try Data("[[Kyoto]] [[Kyoto]]\n".utf8).write(to: index)

        let trip = workspace.url.appendingPathComponent("Kyoto Trip.md")
        try FileManager.default.moveItem(at: new, to: trip)
        let again = LinkFollower.follow(
            from: new, to: trip, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: captured.histories
        )
        #expect(again.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]] [[Kyoto]]\n")
    }

    /// A taken link stays taken while its note reads it, though the item moves on from its name; a note that no longer
    /// holds it is found as it is now, its history empty.
    @Test
    func aTakenLinkStaysTakenWhileItsNoteReadsIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Kyoto]] [[Japan]]\n", to: "Index.md")
        let other = try workspace.write("[[Kyoto]]\n", to: "Other.md")
        let old = try workspace.write("# J\n", to: "Japan.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let captured = LinkFollower.follow(from: old, to: new, in: [index, other], carried: false, rewrites: nil, root: workspace.url)
        #expect(captured.histories[other]?.taken["Kyoto"] == 1)
        try Data("Kyoto, in plain words.\n".utf8).write(to: other)
        let unread = try workspace.write("[[Kyoto]]\n", to: "Unread.md")

        let trip = workspace.url.appendingPathComponent("Kyoto Trip.md")
        try FileManager.default.moveItem(at: new, to: trip)
        // One holding neither name since, found unread, holds nothing taken either.
        var earlier = captured.histories
        earlier[unread] = earlier[other]
        try Data("# Unread\n".utf8).write(to: unread)
        let again = LinkFollower.follow(
            from: new, to: trip, in: [index, other, unread], carried: false, rewrites: nil, root: workspace.url, leaving: earlier
        )
        #expect(again.histories[index]?.taken["Kyoto"] == 1)
        #expect(again.histories[other] == LinkFollower.WikiHistory())
        #expect(again.histories[unread] == LinkFollower.WikiHistory())
    }

    /// A link that may have led to the item among others, and leads to another file alone once it moves, is said again
    /// by the move's redo, as by the move; its undo, which makes it ambiguous as it was, says nothing.
    @Test
    func aRedoSaysALinkItsMoveLeftLeadingElsewhere() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# B\n", to: "B/Kyoto.md")
        let old = try workspace.write("# A\n", to: "A/Kyoto.md")
        let index = try workspace.write("[[Kyoto]]\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("A/Osaka.md")
        try FileManager.default.moveItem(at: old, to: new)
        let moved = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(moved.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        try FileManager.default.moveItem(at: new, to: old)
        let back = LinkFollower.follow(
            from: new, to: old, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: moved.histories
        )
        #expect(back.unrewritten.isEmpty)

        try FileManager.default.moveItem(at: old, to: new)
        let redone = LinkFollower.follow(
            from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: back.histories
        )
        #expect(redone.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]]\n")
    }

    /// A link by a name that leads to the item among others, before the move and after it, is unsaid on undo, as it was;
    /// one more written by it since, which may be the item's, is said as the move is redone.
    @Test
    func aLinkWrittenSinceByAnAmbiguousNameIsSaid() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# T\n", to: "Trips/README.md")
        let old = try workspace.write("# I\n", to: "Inbox/README.md")
        let index = try workspace.write("[[README]]\n", to: "Index.md")
        let new = try workspace.folder("Archive").appendingPathComponent("README.md")
        try FileManager.default.moveItem(at: old, to: new)
        let moved = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(moved.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        try FileManager.default.moveItem(at: new, to: old)
        let back = LinkFollower.follow(
            from: new, to: old, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: moved.histories
        )
        #expect(back.unrewritten.isEmpty)

        try Data("[[README]] [[README]]\n".utf8).write(to: index)
        try FileManager.default.moveItem(at: old, to: new)
        let redone = LinkFollower.follow(
            from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: back.histories
        )
        #expect(redone.unrewritten.map(\.lastPathComponent) == ["Index.md"])
    }

    /// A name a follow both wrote and took, said as the next name leaves it leading elsewhere, isn't said again at the
    /// names after, as an auto-named note's title is typed: it no longer reaches the note.
    @Test
    func aLinkSaidAsItsNameLeavesIsntSaidAtEachNameAfter() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Untitled]] [[Kyoto]]\n", to: "Index.md")
        var name = try workspace.write("# Kyoto\n", to: "Untitled.md")
        var histories: [URL: LinkFollower.WikiHistory] = [:]
        var said: [[String]] = []
        for next in ["Kyoto", "Kyoto Trip", "Kyoto Trip 2"] {
            let renamed = workspace.url.appendingPathComponent(next + ".md")
            try FileManager.default.moveItem(at: name, to: renamed)
            let outcome = LinkFollower.follow(
                from: name, to: renamed, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: histories
            )
            said.append(outcome.unrewritten.map(\.lastPathComponent))
            histories = outcome.histories
            name = renamed
        }
        #expect(said == [["Index.md"], ["Index.md"], []])
        #expect(try contents(of: index) == "[[Kyoto]] [[Kyoto]]\n")
    }

    /// A name a follow both wrote and took, leading to the item alone, is said once the item moves where it leads to it
    /// among others: one of its links is the item's, and may lead to the other now.
    @Test
    func aWrittenNameLeftAmongOthersIsSaid() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Japan]] [[Kyoto]]\n", to: "Index.md")
        let old = try workspace.write("# J\n", to: "Japan.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let captured = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Kyoto]] [[Kyoto]]\n")

        let filed = workspace.url.appendingPathComponent("Notes/Kyoto.md")
        _ = try workspace.folder("Notes")
        try FileManager.default.moveItem(at: new, to: filed)
        let moved = LinkFollower.follow(
            from: new, to: filed, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: captured.histories
        )
        #expect(moved.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]] [[Kyoto]]\n")
    }

    /// A taken link's count shrinks as its note loses some, so one written again after is told apart and said.
    @Test
    func aTakenCountShrinksWithItsLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Kyoto]] [[Kyoto]]\n", to: "Index.md")
        let old = try workspace.write("# J\n", to: "Japan.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let captured = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(captured.histories[index]?.taken["Kyoto"] == 2)
        try Data("[[Kyoto]]\n".utf8).write(to: index)
        try FileManager.default.moveItem(at: new, to: old)
        let back = LinkFollower.follow(
            from: new, to: old, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: captured.histories
        )
        #expect(back.histories[index]?.taken["Kyoto"] == 1)
        try FileManager.default.moveItem(at: old, to: new)
        let redone = LinkFollower.follow(
            from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: back.histories
        )
        try Data("[[Kyoto]] [[Kyoto]]\n".utf8).write(to: index)

        let trip = workspace.url.appendingPathComponent("Kyoto Trip.md")
        try FileManager.default.moveItem(at: new, to: trip)
        let again = LinkFollower.follow(
            from: new, to: trip, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: redone.histories
        )
        #expect(again.unrewritten.map(\.lastPathComponent) == ["Index.md"])
    }

    /// Histories follow their notes as an item moves: those at or inside it to where they land, and none kept for what
    /// was at its new place.
    @Test
    func historiesFollowTheirNotesAsAnItemMoves() {
        let history = LinkFollower.WikiHistory(taken: ["Kyoto": 1])
        let root = URL(fileURLWithPath: "/w")
        let histories = [
            root.appendingPathComponent("Japan/Kyoto.md"): history,
            root.appendingPathComponent("Japan"): history,
            root.appendingPathComponent("Index.md"): history,
            root.appendingPathComponent("Nippon/Old.md"): history
        ]
        let moved = LinkFollower.histories(histories, movedFrom: root.appendingPathComponent("Japan"), to: root.appendingPathComponent("Nippon"))
        #expect(Set(moved.keys.map(\.path)) == ["/w/Nippon/Kyoto.md", "/w/Nippon", "/w/Index.md"])
    }

    /// An undo's follow back of a note edited since puts back the wiki links its move wrote, and leaves those the move
    /// took for the item as they were, unsaid; one it both wrote and took can't be told apart, so it's said.
    @Test
    func anUndoFollowsBackOnlyTheWikiLinksItsMoveWrote() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let wrote = try workspace.write("[[Kyoto Trip]]\n", to: "Wrote.md")
        let took = try workspace.write("[[Kyoto]] [t](Kyoto%20Trip.md)\n", to: "Took.md")
        let both = try workspace.write("[[Kyoto]] [[Kyoto Trip]]\n", to: "Both.md")
        let old = try workspace.write("# T\n", to: "Kyoto Trip.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)
        let notes = [wrote, took, both]
        let outcome = LinkFollower.follow(from: old, to: new, in: notes, carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: wrote) == "[[Kyoto]]\n")
        #expect(try contents(of: took) == "[[Kyoto]] [t](Kyoto.md)\n")
        #expect(Set(outcome.unrewritten.map(\.lastPathComponent)) == ["Took.md", "Both.md"])
        for note in notes {
            try Data((try contents(of: note) + "More\n").utf8).write(to: note)
        }
        try FileManager.default.moveItem(at: new, to: old)

        let unrestored = LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil, root: workspace.url)
        #expect(try contents(of: wrote) == "[[Kyoto Trip]]\nMore\n")
        #expect(try contents(of: took) == "[[Kyoto]] [t](Kyoto%20Trip.md)\nMore\n")
        #expect(unrestored.map(\.lastPathComponent) == ["Both.md"])
    }
}
