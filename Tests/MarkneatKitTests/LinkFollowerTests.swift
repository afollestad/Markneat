import CryptoKit
import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// The links of a workspace's other notes following an item that moved or was renamed (`LinkFollower`), and going
/// back with an undo.
struct LinkFollowerTests {
    func notes(in workspace: TemporaryFolder) -> [URL] {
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

    /// Compared by bytes: Swift takes the two spellings for one.
    @Test(arguments: ["\u{DC}bersicht.md", "ガイド.md", "한글.md", "\u{FA19}社.md", "\u{FA1B}田ガイド.md"])
    func aLinkToARenamedNoteIsWrittenComposed(name: String) throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# Guide\n", to: "Guide.md")
        let index = try workspace.write("[g](Guide.md) [[Guide]] [[./Guide.md]]\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent(name)
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil, root: workspace.url)

        #expect(try Data(contentsOf: index) == Data("[g](\(name)) [[\(name.dropLast(3))]] [[./\(name)]]\n".utf8))

        try FileManager.default.moveItem(at: new, to: old)
        _ = LinkFollower.follow(from: new, to: old, in: notes(in: workspace), rewrites: nil, root: workspace.url)
        #expect(try String(contentsOf: index, encoding: .utf8) == "[g](Guide.md) [[Guide]] [[./Guide.md]]\n")

        try workspace.write("[g](\(new.lastPathComponent))\n", to: "Index.md")
        _ = LinkFollower.follow(from: new, to: old, in: notes(in: workspace), rewrites: nil, root: workspace.url)
        #expect(try String(contentsOf: index, encoding: .utf8) == "[g](Guide.md)\n", "As a file URL spells it")
    }

    /// Letters keyboards type as one character, which a file URL and both normal forms spell otherwise.
    @Test(arguments: [
        "\u{9B8}\u{9AE}\u{9DF}", "\u{9AA}\u{9DC}\u{9BE}", "\u{A16}\u{A41}\u{A36}\u{A40}", "\u{B13}\u{B5C}\u{B3F}\u{B06}", "\u{95C}",
        "\u{F57}\u{F0B}\u{F62}\u{F0B}\u{F4F}", "\u{F43}\u{F0B}\u{F4A}", "\u{391}\u{374}",
        "\u{645}\u{64F}\u{62F}\u{64E}\u{631}\u{651}\u{650}\u{633}", "\u{645}\u{62D}\u{645}\u{651}\u{64E}\u{62F}",
        "\u{5E9}\u{5B7}\u{5D1}\u{5BC}\u{5B8}\u{5EA}", "Ti\u{EA}\u{301}ng", "Ph\u{1A1}\u{309}", "H\u{F4}\u{323}i",
        "\u{D9A}\u{DDC}\u{DCA}\u{DBD}"
    ])
    func aLinkTypedWithALetterThatIsSplitFollows(name: String) throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# Note\n", to: "\(name).md")
        let index = try workspace.write("[a](\(name).md) [[\(name)]]\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("New.md")
        try FileManager.default.moveItem(at: old, to: new)

        _ = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil, root: workspace.url)

        #expect(try contents(of: index) == "[a](New.md) [[New]]\n")
    }

    /// Their marks have one spelling, so notes that don't hold the name are skipped unread.
    @Test(arguments: ["\u{E17}\u{E35}\u{E48}\u{E19}\u{E35}\u{E48}", "\u{938}\u{94D}\u{924}\u{94D}\u{930}\u{940}"])
    func aThaiOrHindiNameIsLookedFor(name: String) {
        #expect(LinkFollower.needles(for: name).contains(Array(name.utf8)))
    }

    /// U+06DD joins the bracket after it, and U+200C the one before.
    @Test(arguments: ["t\u{6DD}", "\u{200C}t"])
    func aLinkWhoseTextJoinsItsBracketFollows(text: String) throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# Note\n", to: "Old.md")
        let index = try workspace.write("[\(text)](Old.md) x\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("New.md")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil, root: workspace.url)

        #expect(try contents(of: index) == "[\(text)](New.md) x\n")
        #expect(outcome.unrewritten.isEmpty)
    }

    /// Finder shows it as `Q3/Q4`; unescaped, `Q3:` would read as a URL's scheme.
    @Test
    func aLinkFollowsToAndFromANameWithASlash() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# Note\n", to: "Plan.md")
        let index = try workspace.write("[a](Plan.md)\n", to: "Index.md")
        let new = workspace.url.appendingPathComponent("Q3:Q4.md")
        #expect(AssetImporter.relativePath(of: new, from: workspace.url) == "Q3%3AQ4.md")

        try FileManager.default.moveItem(at: old, to: new)
        _ = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[a](Q3%3AQ4.md)\n")

        try FileManager.default.moveItem(at: new, to: old)
        _ = LinkFollower.follow(from: new, to: old, in: notes(in: workspace), rewrites: nil, root: workspace.url)
        #expect(try contents(of: index) == "[a](Plan.md)\n")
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

    @Test
    func aLegacyEncodedNoteFollowsALinkThroughAnAccentedFolder() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let old = try workspace.write("# A\n", to: "R\u{E9}sum\u{E9}s/a.md")
        let index = try workspace.write("", to: "Index.md")
        try #require("D\u{E9}j\u{E0} [r](R\u{E9}sum\u{E9}s/a.md)\n".data(using: .windowsCP1252)).write(to: index)
        let new = old.deletingLastPathComponent().appendingPathComponent("b.md")
        try FileManager.default.moveItem(at: old, to: new)

        let followed = LinkFollower.follow(from: old, to: new, in: notes(in: workspace), rewrites: nil)

        #expect(followed.unrewritten.isEmpty)
        #expect(try Data(contentsOf: index) == "D\u{E9}j\u{E0} [r](R\u{E9}sum\u{E9}s/b.md)\n".data(using: .windowsCP1252))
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

    /// A link in a footnote follows, in whichever of its blocks, and a folder written with its slash keeps it.
    @Test
    func footnotesFollowAndFoldersKeepTheirSlash() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# J\n", to: "Trips/Japan.md")
        let note = "[^1]: The [plan](Trips/Japan.md).\n\n    Its [map](Trips/Japan.md#map):\n\n    - [Kyoto](Trips/Japan.md#kyoto)\n"
        let index = try workspace.write("See[^1] and [t](Trips/).\n\n" + note, to: "Index.md")
        let old = workspace.url.appendingPathComponent("Trips")
        let new = workspace.url.appendingPathComponent("Travel")
        try FileManager.default.moveItem(at: old, to: new)

        let outcome = LinkFollower.follow(from: old, to: new, in: [index], carried: false, rewrites: nil)
        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: index) == "See[^1] and [t](Travel/).\n\n" + note.replacingOccurrences(of: "Trips/", with: "Travel/"))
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
}

extension FileManager {
    /// Whether temporary folders are on a volume that doesn't tell names apart by case, as macOS's usually is.
    var temporaryDirectoryIsCaseInsensitive: Bool {
        let keys = try? temporaryDirectory.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return keys?.volumeSupportsCaseSensitiveNames == false
    }
}
