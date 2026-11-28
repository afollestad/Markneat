import CryptoKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The links of a workspace's other notes following an item that moved or was renamed (`LinkFollower`), and going
/// back with an undo.
struct LinkFollowerTests {
    private func notes(in workspace: TemporaryFolder) -> [URL] {
        let index = FileManager.default.enumerator(at: workspace.url, includingPropertiesForKeys: nil)
        return (index?.allObjects as? [URL] ?? []).filter { MarkdownFileTypes.isMarkdown($0) }
    }

    /// Every spelling of a link to the moved note follows it, written as the move writes one: relative, percent-encoded,
    /// angled, a reference definition, an HTML tag, with its anchor; other links stay.
    @Test
    func linksToAMovedNoteFollowIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Trip\n", to: "Notes/Trip Plan.md")
        let markdown = "[a](Notes/Trip%20Plan.md#day-1) [b](<Notes/Trip Plan.md>) [c][r] <a href=\"Notes/Trip%20Plan.md\">d</a> "
            + "[e](Notes/Other.md) [f](https://x.org)\n\n[r]: ./Notes/Trip%20Plan.md\n"
        let index = try workspace.write(markdown, to: "Index.md")
        let old = workspace.url.appendingPathComponent("Notes/Trip Plan.md")
        let new = try workspace.folder("Archive").appendingPathComponent("Trip Plan.md")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil)

        #expect(outcome.unrewritten.isEmpty)
        #expect(outcome.followed.map(\.url.lastPathComponent) == ["Index.md"])
        let followed = try contents(of: index)
        #expect(followed == "[a](Archive/Trip%20Plan.md#day-1) [b](<Archive/Trip%20Plan.md>) [c][r] "
            + "<a href=\"Archive/Trip%20Plan.md\">d</a> [e](Notes/Other.md) [f](https://x.org)\n\n[r]: Archive/Trip%20Plan.md\n")
    }

    /// Links into a moved folder follow it; a renamed folder's own notes, climbing out and back in by the old name, do too.
    @Test
    func linksIntoARenamedFolderFollowIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        let inside = try workspace.write("[j](../Trips/Japan.md)\n", to: "Trips/Index.md")
        let outside = try workspace.write("![m](Trips/map.png) [j](trips/japan.md)\n", to: "Home.md")
        let old = workspace.url.appendingPathComponent("Trips")
        let new = workspace.url.appendingPathComponent("Travel")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), carried: false, rewrites: nil)

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: new.appendingPathComponent("Index.md")) == "[j](Japan.md)\n")
        let home = try contents(of: outside)
        // What's past the folder keeps its spelling, which the volume reads in any case.
        #expect(home == "![m](Travel/map.png) [j](Travel/japan.md)\n")
        _ = inside
    }

    /// Undone, each note goes back as it was; one edited since follows back instead, its edit kept.
    @Test
    func anUndoPutsLinksBack() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Trip\n", to: "Notes/Trip.md")
        let kept = try workspace.write("[t](<Notes/Trip.md>)\n", to: "A.md")
        let edited = try workspace.write("[t](Notes/Trip.md)\n", to: "B.md")
        let old = workspace.url.appendingPathComponent("Notes/Trip.md")
        let new = try workspace.folder("Archive").appendingPathComponent("Trip.md")
        try FileManager.default.moveItem(at: old, to: new)
        let outcome = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil)
        try Data("Edited. [t](Archive/Trip.md)\n".utf8).write(to: edited)
        try FileManager.default.moveItem(at: new, to: old)

        let unrestored = LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil)

        #expect(unrestored.isEmpty)
        #expect(try contents(of: kept) == "[t](<Notes/Trip.md>)\n")
        #expect(try contents(of: edited) == "Edited. [t](Notes/Trip.md)\n")
    }

    /// A renamed folder's own notes go back with it on undo, their links as they were.
    @Test
    func anUndoneFolderRenamePutsItsOwnNotesBack() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        try workspace.write("[j](../Trips/Japan.md)\n", to: "Trips/Index.md")
        let old = workspace.url.appendingPathComponent("Trips")
        let new = workspace.url.appendingPathComponent("Travel")
        try FileManager.default.moveItem(at: old, to: new)
        let outcome = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), carried: false, rewrites: nil)
        try FileManager.default.moveItem(at: new, to: old)

        let unrestored = LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil)
        #expect(unrestored.isEmpty)
        #expect(try contents(of: old.appendingPathComponent("Index.md")) == "[j](../Trips/Japan.md)\n")
    }

    /// Links to a renamed alias (a symbolic link) stay links to it, not to the note it leads to.
    @Test
    func linksToARenamedAliasStayOnIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Real\n", to: "Real.md")
        let index = try workspace.write("[a](Alias.md)\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Alias.md")
        let new = workspace.url.appendingPathComponent("Alias 2.md")
        try FileManager.default.createSymbolicLink(atPath: new.path, withDestinationPath: "Real.md")

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        #expect(try contents(of: index) == "[a](Alias%202.md)\n")
    }

    /// Links to a note named in another script follow it in each spelling: as written, and percent-encoded.
    @Test
    func linksToANoteNamedInAnotherScriptFollowIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# 日本\n", to: "日本.md")
        let written = try workspace.write("[a](日本.md)\n", to: "Written.md")
        let encoded = try workspace.write("[b](%E6%97%A5%E6%9C%AC.md)\n", to: "Encoded.md")
        let old = workspace.url.appendingPathComponent("日本.md")
        let new = workspace.url.appendingPathComponent("旅行.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), carried: false, rewrites: nil)
        #expect(try contents(of: written) == "[a](旅行.md)\n")
        #expect(try contents(of: encoded) == "[b](旅行.md)\n")
    }

    /// An alias note (a symbolic link) is left as it is, never written through to the note it leads to, whose links
    /// lead from its own folder.
    @Test
    func anAliasNoteIsntWrittenThrough() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let real = try workspace.write("[s](Status.md)\n", to: "Projects/Plan.md")
        try workspace.write("# S\n", to: "Projects/Status.md")
        let old = try workspace.write("# S\n", to: "Inbox/Status.md")
        let alias = workspace.url.appendingPathComponent("Inbox/Plan.md")
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: "../Projects/Plan.md")
        let new = workspace.url.appendingPathComponent("Inbox/Done.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [alias, real], carried: false, rewrites: nil)
        #expect(try contents(of: real) == "[s](Status.md)\n")
    }

    /// A note in a legacy encoding, whose bytes spell a name in other letters, is read all the same: rewritten, or
    /// reported.
    @Test
    func aLegacyEncodedNoteIsRead() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# É\n", to: "Été.md")
        let note = workspace.url.appendingPathComponent("Latin.md")
        try Data(Array("[x](".utf8) + [0xC9, 0x74, 0xE9] + Array(".md) caf".utf8) + [0xE9, 0x0A]).write(to: note)
        let old = workspace.url.appendingPathComponent("Été.md")
        let new = workspace.url.appendingPathComponent("Summer.md")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: [note], carried: false, rewrites: nil)
        #expect((outcome.followed.map(\.url) + outcome.unrewritten).map(\.lastPathComponent) == ["Latin.md"])
    }

    /// An undo reports a followed note it can't read any more (made an alias since), rather than leaving its links
    /// leading where the item was without a word.
    @Test
    func anUndoReportsAFollowedNoteItCantRead() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# T\n", to: "Trip.md")
        try workspace.write("# O\n", to: "Other.md")
        let index = try workspace.write("[t](Trip.md)\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Trip.md")
        let new = workspace.url.appendingPathComponent("Plans.md")
        try FileManager.default.moveItem(at: old, to: new)
        let outcome = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        try FileManager.default.moveItem(at: new, to: old)
        try FileManager.default.removeItem(at: index)
        try FileManager.default.createSymbolicLink(atPath: index.path, withDestinationPath: "Other.md")

        let unrestored = LinkFollower.undo(outcome.followed, from: old, to: new, rewrites: nil)
        #expect(unrestored.map(\.lastPathComponent) == ["Index.md"])
    }

    /// A link in a footnote follows, and a folder written with its slash keeps it.
    @Test
    func footnotesFollowAndFoldersKeepTheirSlash() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        let index = try workspace.write("See[^1] and [t](Trips/).\n\n[^1]: The [plan](Trips/Japan.md).\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Trips")
        let new = workspace.url.appendingPathComponent("Travel")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: index) == "See[^1] and [t](Travel/).\n\n[^1]: The [plan](Travel/Japan.md).\n")
    }

    /// A folder renamed only in case: a link into it written with its old name takes the new case.
    @Test(.enabled(if: FileManager.default.temporaryDirectoryIsCaseInsensitive, "The temporary folder's volume tells case apart"))
    func aCaseOnlyFolderRenameRespellsTheOldName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        let index = try workspace.write("[a](Trips/Japan.md)\n", to: "Index.md")
        let old = workspace.url.appendingPathComponent("Trips")
        let new = workspace.url.appendingPathComponent("trips")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        #expect(try contents(of: index) == "[a](trips/Japan.md)\n")
    }

    /// A note renamed only in case: a link written as its old name takes the new case, as a reader that tells case
    /// apart needs; one in a third spelling, which still leads there, stays.
    @Test(.enabled(if: FileManager.default.temporaryDirectoryIsCaseInsensitive, "The temporary folder's volume tells case apart"))
    func aCaseOnlyRenameRespellsOnlyTheOldName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# J\n", to: "Trips/Japan.md")
        let index = try workspace.write("[a](Trips/Japan.md) [b](Trips/JAPAN.md)\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("Trips/japan.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        #expect(try contents(of: index) == "[a](Trips/japan.md) [b](Trips/JAPAN.md)\n")
    }

    /// Wiki links follow as Obsidian finds them, by the end of their path: a renamed folder's name in a path changes and
    /// a bare name stays, as written; a renamed note's name changes, by a longer path where the new name is another's too; one
    /// opening `../` is re-aimed from its note's folder; one that may have named another file of the name is left, and
    /// its note reported.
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
        // The bare `[[Kyoto]]` may have meant either Kyoto.
        #expect(renamed.unrewritten.map(\.lastPathComponent) == ["Index.md"])

        let japan = travel.appendingPathComponent("Japan.md")
        let plan = travel.appendingPathComponent("Plan.md")
        try FileManager.default.moveItem(at: japan, to: plan)
        _ = LinkFollower.follow(from: japan, to: plan, in: [index], carried: false, rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[[Travel/Plan]] [[Travel/Plan|J]] [[../Travel/Plan]] [[Kyoto]] [[Travel/Kyoto]]\n")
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
    /// since is reported.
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
}

extension FileManager {
    /// Whether temporary folders are on a volume that doesn't tell names apart by case, as macOS's usually is.
    var temporaryDirectoryIsCaseInsensitive: Bool {
        let keys = try? temporaryDirectory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return keys?.volumeSupportsCaseSensitiveNames == false
    }
}
