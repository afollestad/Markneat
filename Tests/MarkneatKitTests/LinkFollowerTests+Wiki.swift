import CryptoKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Obsidian's wiki links following an item that moved or was renamed (`LinkFollower+Wiki.swift`), by name as Obsidian
/// finds them.
extension LinkFollowerTests {
    /// Wiki links follow as Obsidian finds them, by the end of their path: a renamed folder's name in a path changes and
    /// a bare name stays, as written; a renamed note's name changes, by a longer path where the new name is another's too; one
    /// opening `../` is re-aimed from its note's folder; one naming nothing the rename changed is left.
    @Test
    func wikiLinksFollowByName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        try workspace.write("# P\n", to: "Plan.md")
        try workspace.write("# K\n", to: "Other/Kyoto.md")
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[japan]] [[Trips/Japan|J]] [[../Trips/Japan]] [[Kyoto]] [[Trips/Kyoto]]\n", to: "Notes/Index.md")
        let trips = workspace.url.appendingPathComponent("Trips")
        let travel = workspace.url.appendingPathComponent("Travel")
        try FileManager.default.moveItem(at: trips, to: travel)

        let renamed = LinkFollower.follow(from: trips, to: travel, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[japan]] [[Travel/Japan|J]] [[../Travel/Japan]] [[Kyoto]] [[Travel/Kyoto]]\n")
        // The bare `[[Kyoto]]`, though either Kyoto, names nothing the rename changed: it's left, and not reported.
        #expect(renamed.unrewritten.isEmpty)

        let japan = travel.appendingPathComponent("Japan.md")
        let plan = travel.appendingPathComponent("Plan.md")
        try FileManager.default.moveItem(at: japan, to: plan)
        _ = LinkFollower.follow(from: japan, to: plan, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Travel/Plan]] [[Travel/Plan|J]] [[../Travel/Plan]] [[Kyoto]] [[Travel/Kyoto]]\n")

        // Renaming one Kyoto, the bare `[[Kyoto]]` may have meant either: it's left, and reported.
        let kyoto = travel.appendingPathComponent("Kyoto.md")
        let nara = travel.appendingPathComponent("Nara.md")
        try FileManager.default.moveItem(at: kyoto, to: nara)
        let ambiguous = LinkFollower.follow(from: kyoto, to: nara, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Travel/Plan]] [[Travel/Plan|J]] [[../Travel/Plan]] [[Kyoto]] [[Travel/Nara]]\n")
        #expect(ambiguous.unrewritten.map(\.lastPathComponent) == ["Index.md"])
    }
    /// A wiki link no shorter path of the item's new place leads to alone gets its path from the root, which Obsidian
    /// takes first; one that still leads there alone keeps its spelling; front matter's links follow; a look-alike in
    /// code, of a name two files have, isn't reported; one in a footnote read as written is.
    @Test
    func wikiLinksFollowFromTheRootAndInFrontMatter() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        try workspace.write("# J\n", to: "Old/Japan.md")
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        try workspace.write("# K\n", to: "Old/Kyoto.md")
        let index = try workspace.write("---\nup: \"[[Trips/Japan]]\"\n---\n\n[[Trips/Japan]] [[trips/kyoto]]\n", to: "Index.md")
        let code = try workspace.write("```\n[[Kyoto]]\n```\n", to: "Code.md")
        let footnote = try workspace.write("See[^1].\n\n[^1]: Related:\n    - [[Trips/Kyoto]]\n", to: "Notes.md")
        let japan = workspace.url.appendingPathComponent("Trips/Japan.md")
        let moved = workspace.url.appendingPathComponent("Japan.md")
        try FileManager.default.moveItem(at: japan, to: moved)

        _ = LinkFollower.follow(from: japan, to: moved, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "---\nup: \"[[Japan]]\"\n---\n\n[[Japan]] [[trips/kyoto]]\n")

        let kyoto = workspace.url.appendingPathComponent("Trips/Kyoto.md")
        let archived = try workspace.folder("Archive").appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: kyoto, to: archived)
        let outcome = LinkFollower.follow(from: kyoto, to: archived, in: [index, code, footnote], carried: false, rewrites: nil, root: workspace.url)
        // A new path is written as the files spell it.
        #expect(try contents(of: index) == "---\nup: \"[[Japan]]\"\n---\n\n[[Japan]] [[Archive/Kyoto]]\n")
        #expect(outcome.unrewritten.map(\.lastPathComponent) == ["Notes.md"])
    }
    /// A folder beside its note (`Japan/`, `Japan.md`): a relative link without `.md` names the note, never the folder,
    /// so renaming the folder leaves it, while links into it follow; a path from the root keeps its `/`; front matter
    /// can't take a name YAML's quoting can't hold, which is reported instead.
    @Test
    func wikiLinksNameNotesNotFoldersAndKeepWhatTheyCanHold() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        try workspace.write("# D\n", to: "Trips/Japan/Day1.md")
        let index = try workspace.write("[[../Japan]] [[../Japan/Day1]] [[/Trips/Japan/Day1]]\n", to: "Trips/Sub/Index.md")
        let old = workspace.url.appendingPathComponent("Trips/Japan")
        let new = workspace.url.appendingPathComponent("Trips/Nippon")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[../Japan]] [[../Nippon/Day1]] [[/Trips/Nippon/Day1]]\n")

        let properties = try workspace.write("---\nup: \"[[Day1]]\"\n---\n\n[[Day1]]\n", to: "Properties.md")
        let day = new.appendingPathComponent("Day1.md")
        let quoted = new.appendingPathComponent("The \"Best\" Day.md")
        try FileManager.default.moveItem(at: day, to: quoted)
        let outcome = LinkFollower.follow(from: day, to: quoted, in: [properties], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: properties) == "---\nup: \"[[Day1]]\"\n---\n\n[[The \"Best\" Day]]\n")
        #expect(outcome.unrewritten.map(\.lastPathComponent) == ["Properties.md"])
    }
    /// A workspace whose folder is reached through a symbolic link still follows its wiki links.
    @Test
    func wikiLinksFollowInAWorkspaceReachedThroughALink() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Real/Japan.md")
        let link = workspace.url.appendingPathComponent("Vault")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "Real")
        let index = try workspace.write("[[Japan]]\n", to: "Real/Index.md")
        let old = link.appendingPathComponent("Japan.md")
        let new = link.appendingPathComponent("Nippon.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: link)
        #expect(try contents(of: index) == "[[Nippon]]\n")
    }
    /// A note in a folder linked into the workspace from elsewhere follows by the path the workspace reaches it by; a
    /// relative link without `.md` names the note beside a file of its bare name, which a rename leaves.
    @Test
    func wikiLinksFollowThroughALinkedFolderAndPreferNotes() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try elsewhere.write("# J\n", to: "Japan.md")
        let shared = workspace.url.appendingPathComponent("Shared")
        try FileManager.default.createSymbolicLink(atPath: shared.path, withDestinationPath: elsewhere.url.path)
        try workspace.write("# T\n", to: "Notes/TODO.md")
        try workspace.write("plain\n", to: "Notes/TODO")
        let index = try workspace.write("[[Japan]] [[Shared/Japan]] [[../Shared/Japan]] [[./TODO]] \\\\[[Japan]]\n", to: "Notes/Index.md")
        let old = shared.appendingPathComponent("Japan.md")
        let new = shared.appendingPathComponent("Nippon.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        // A relative link stays within the workspace's own paths; a link after an escaped backslash is one.
        #expect(try contents(of: index) == "[[Nippon]] [[Shared/Nippon]] [[../Shared/Nippon]] [[./TODO]] \\\\[[Nippon]]\n")

        let todo = workspace.url.appendingPathComponent("Notes/TODO")
        let tasks = workspace.url.appendingPathComponent("Notes/Tasks")
        try FileManager.default.moveItem(at: todo, to: tasks)
        _ = LinkFollower.follow(from: todo, to: tasks, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Nippon]] [[Shared/Nippon]] [[../Shared/Nippon]] [[./TODO]] \\\\[[Nippon]]\n")
    }
    /// A folder linked out to one that holds the workspace isn't walked, so the workspace's names aren't listed twice.
    @Test
    func aLinkOutToWhatHoldsTheWorkspaceIsntWalked() throws {
        let outer = try TemporaryFolder()
        defer { outer.cleanUp() }
        try outer.write("# J\n", to: "Vault/Trips/Japan.md")
        let vault = outer.url.appendingPathComponent("Vault")
        let index = try outer.write("[[Japan]]\n", to: "Vault/Index.md")
        try FileManager.default.createDirectory(at: vault.appendingPathComponent("Sub"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(atPath: vault.appendingPathComponent("Sub/up").path, withDestinationPath: outer.url.path)
        let old = vault.appendingPathComponent("Trips/Japan.md")
        let new = vault.appendingPathComponent("Trips/Nippon.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: vault)
        #expect(try contents(of: index) == "[[Nippon]]\n")
    }
    /// Renaming an empty folder beside its note leads no link anywhere: none is reported.
    @Test
    func anEmptyFolderRenamedBesideItsNoteReportsNothing() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Japan.md")
        let index = try workspace.write("[[Japan]]\n", to: "Index.md")
        let old = try workspace.folder("Japan")
        let new = workspace.url.appendingPathComponent("Nippon")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: index) == "[[Japan]]\n")
    }
    /// An item the workspace reaches through a folder link its listing skips (one inside the vault, `Current` for
    /// `Projects/2026`) is placed by its real path, which links name it by: a rename there, and a move out, follow.
    @Test
    func anItemReachedThroughASkippedLinkFollowsByItsRealPlace() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Projects/2026/Trips/Japan.md")
        try workspace.write("# K\n", to: "Projects/2026/Kyoto.md")
        _ = try workspace.folder("Notes")
        try FileManager.default.createSymbolicLink(atPath: workspace.url.appendingPathComponent("Current").path, withDestinationPath: "Projects/2026")
        let index = try workspace.write("[[Trips/Japan]] [[Projects/2026/Kyoto]]\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Current/Trips")
        let new = workspace.url.appendingPathComponent("Current/Travel")
        try FileManager.default.moveItem(at: old, to: new)

        let renamed = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(renamed.unrewritten.isEmpty)
        #expect(try contents(of: index) == "[[Travel/Japan]] [[Projects/2026/Kyoto]]\n")

        let kyoto = workspace.url.appendingPathComponent("Current/Kyoto.md")
        let moved = workspace.url.appendingPathComponent("Notes/Kyoto.md")
        try FileManager.default.moveItem(at: kyoto, to: moved)
        _ = LinkFollower.follow(from: kyoto, to: moved, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Travel/Japan]] [[Notes/Kyoto]]\n")
    }
    /// An undo puts a wiki link back by name, which leads where it did only while the name does: one a new note took
    /// since is put back as written, and reported.
    @Test
    func anUndoReportsAWikiLinkWhoseNameANewNoteTook() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        let index = try workspace.write("[[Japan]]\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Trips/Japan.md")
        let new = workspace.url.appendingPathComponent("Trips/Nippon.md")
        try FileManager.default.moveItem(at: old, to: new)
        let outcome = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        try FileManager.default.moveItem(at: new, to: old)
        #expect(LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil, root: workspace.url).isEmpty)

        try FileManager.default.moveItem(at: old, to: new)
        let redone = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        try workspace.write("# Another\n", to: "Japan.md")
        try FileManager.default.moveItem(at: new, to: old)
        let unrestored = LinkFollower.undo(redone.followed, from: old, to: new, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Japan]]\n")
        #expect(unrestored.map(\.lastPathComponent) == ["Index.md"])
    }
    /// A note the workspace reaches through a folder link its listing skips is read from that folder's real place, as
    /// its item is, so its relative links follow; a link to `/` is an ancestor of everything, never walked.
    @Test
    func aNoteReachedThroughASkippedLinkFollowsItsRelativeLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("[[./Kyoto#Plan]]\n", to: "Projects/2026/Trips/Kyoto.md")
        try FileManager.default.createSymbolicLink(atPath: workspace.url.appendingPathComponent("Current").path, withDestinationPath: "Projects/2026")
        let note = workspace.url.appendingPathComponent("Current/Trips/Kyoto.md")
        let renamed = workspace.url.appendingPathComponent("Current/Trips/Osaka.md")
        try FileManager.default.moveItem(at: note, to: renamed)

        _ = LinkFollower.follow(from: note, to: renamed, in: [renamed], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: renamed) == "[[./Osaka#Plan]]\n")
        #expect(LinkFollower.isAncestor("/", of: "/Users"))
        #expect(!LinkFollower.isAncestor("/Users/a", of: "/Users/ab"))
    }
    /// A link reaching into a renamed folder by a folder inside it, which the new name gives another file to lead to,
    /// follows its file.
    @Test
    func aLinkByAnInnerFolderFollowsWhenTheNewNameWouldCatchIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Japan/Kyoto.md")
        try workspace.write("# K\n", to: "Japan/Sub/Kyoto.md")
        let index = try workspace.write("[[Sub/Kyoto]]\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Japan")
        let new = workspace.url.appendingPathComponent("Sub")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Sub/Sub/Kyoto]]\n")
    }

    /// A note renamed to a name others' bare links took for another file, which a path from the root now gives it, is
    /// said, not rewritten; one dangling that now leads somewhere is left mended. Named again from there, as an
    /// auto-named note is while its title is typed, it leaves the links its last name took as they were, unsaid, and
    /// follows the ones it mended.
    @Test
    func aNoteRenamedOverOthersLinksIsReported() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        let index = try workspace.write("[[Kyoto]] [[Nara]]\n", to: "Index.md")
        // A note of the name elsewhere only makes it ambiguous: not the renamed note's to say, then or as it's named again.
        let draft = try workspace.write("# K\n", to: "Journal/Draft.md")
        let journal = workspace.url.appendingPathComponent("Journal/Kyoto.md")
        try FileManager.default.moveItem(at: draft, to: journal)
        let shared = LinkFollower.follow(from: draft, to: journal, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(shared.unrewritten.isEmpty)
        let journalTrip = workspace.url.appendingPathComponent("Journal/Kyoto Trip.md")
        try FileManager.default.moveItem(at: journal, to: journalTrip)
        let sharedAgain = LinkFollower.follow(
            from: journal, to: journalTrip, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: shared.histories
        )
        #expect(sharedAgain.unrewritten.isEmpty)
        try FileManager.default.removeItem(at: journalTrip)

        let old = try workspace.write("# J\n", to: "Japan.md")
        let new = workspace.url.appendingPathComponent("Kyoto.md")
        try FileManager.default.moveItem(at: old, to: new)

        let captured = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(captured.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        #expect(try contents(of: index) == "[[Kyoto]] [[Nara]]\n")

        let trip = workspace.url.appendingPathComponent("Kyoto Trip.md")
        try FileManager.default.moveItem(at: new, to: trip)
        let again = LinkFollower.follow(
            from: new, to: trip, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: captured.histories
        )
        #expect(again.unrewritten.isEmpty)
        #expect(try contents(of: index) == "[[Kyoto]] [[Nara]]\n")
        // Named back, it takes the link again, and says so.
        try FileManager.default.moveItem(at: trip, to: new)
        let back = LinkFollower.follow(
            from: trip, to: new, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: again.histories
        )
        #expect(back.unrewritten.map(\.lastPathComponent) == ["Index.md"])
        try FileManager.default.moveItem(at: new, to: trip)

        let nara = workspace.url.appendingPathComponent("Nara.md")
        let dangling = try workspace.write("# N\n", to: "Draft.md")
        try FileManager.default.moveItem(at: dangling, to: nara)
        let mended = LinkFollower.follow(from: dangling, to: nara, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(mended.unrewritten.isEmpty)
        // Mended, it's the note's: named again, it follows.
        let naraTrip = workspace.url.appendingPathComponent("Nara Trip.md")
        try FileManager.default.moveItem(at: nara, to: naraTrip)
        let onward = LinkFollower.follow(
            from: nara, to: naraTrip, in: [index], carried: false, rewrites: nil, root: workspace.url, leaving: mended.histories
        )
        #expect(onward.unrewritten.isEmpty)
        #expect(try contents(of: index) == "[[Kyoto]] [[Nara Trip]]\n")
    }

    /// A folder renamed to a name a bare link shares, among two notes of it, says nothing of that link: it names files,
    /// not folders, and leads where it did.
    @Test
    func aFolderRenamedToALinksNameSaysNothingOfIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# K\n", to: "Trips/Kyoto.md")
        try workspace.write("# K\n", to: "Drafts/Kyoto.md")
        let index = try workspace.write("[[Kyoto]]\n", to: "Index.md")
        let drafts = workspace.url.appendingPathComponent("Drafts")
        let folder = workspace.url.appendingPathComponent("Kyoto")
        try FileManager.default.moveItem(at: drafts, to: folder)

        let renamed = LinkFollower.follow(from: drafts, to: folder, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(renamed.unrewritten.isEmpty)
        #expect(try contents(of: index) == "[[Kyoto]]\n")
    }

    /// A folder linked in from elsewhere, renamed, is a folder still: links through it follow.
    @Test
    func aLinkedFolderRenamedFollows() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        try elsewhere.write("# J\n", to: "Japan.md")
        let shared = workspace.url.appendingPathComponent("Shared")
        try FileManager.default.createSymbolicLink(atPath: shared.path, withDestinationPath: elsewhere.url.path)
        let index = try workspace.write("[[Shared/Japan]]\n", to: "Index.md")
        let common = workspace.url.appendingPathComponent("Common")
        try FileManager.default.moveItem(at: shared, to: common)

        _ = LinkFollower.follow(from: shared, to: common, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Common/Japan]]\n")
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
