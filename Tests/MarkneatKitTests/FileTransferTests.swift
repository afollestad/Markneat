import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Moving and copying files with their references kept (`AssetAwareMover`, `MarkdownReferences`), and copying folders
/// in and out of iCloud workspaces (`FolderCopier`).
struct FileTransferTests {
    private static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

    private static func image(at path: String, in folder: TemporaryFolder) throws {
        try png.write(to: folder.write("", to: path))
    }

    private func rewritten(_ markdown: String, _ mapping: [String: String]) -> MarkdownReferences.Rewrite {
        MarkdownReferences.rewrite(Array(markdown.utf8)) { mapping[$0] }
    }

    // MARK: - Rewriting destinations

    @Test
    func rewritesEveryKindOfDestinationAndNothingElse() {
        let markdown = """
            # Trip

            ![photo](a.png "Title") and [ref][r] and <img src="a.png" width="20"> and [x](<my a.png>).

            <p align="center"><img src='a.png' alt="a.png"></p>

            [r]: a.png 'A title'

            """
        let result = rewritten(markdown, ["a.png": "b/a.png", "my a.png": "b/my%20a.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == """
            # Trip

            ![photo](b/a.png "Title") and [ref][r] and <img src="b/a.png" width="20"> and [x](<b/my%20a.png>).

            <p align="center"><img src='b/a.png' alt="a.png"></p>

            [r]: b/a.png 'A title'

            """)
    }

    /// Look-alikes in code and comments are left alone, while the real destinations beside them change; a link the
    /// rewrite can't reach, in a footnote's raw text, is reported.
    @Test
    func leavesCodeAloneAndReportsWhatItCouldNotRewrite() {
        let markdown = """
            See `![x](a.png)` for the syntax, then ![x](a.png). <!-- ![x](a.png) -->

            ```
            ![x](a.png)
            ```

            [^1]: Footnotes stay raw: ![x](a.png)

            """
        let result = rewritten(markdown, ["a.png": "b.png"])
        let text = String(utf8: result.bytes)
        #expect(text.contains("See `![x](a.png)` for the syntax, then ![x](b.png). <!-- ![x](a.png) -->"))
        #expect(text.contains("```\n![x](a.png)\n```"))
        #expect(text.contains("Footnotes stay raw: ![x](a.png)"))
        #expect(result.skipped == ["a.png"])
        #expect(result.isChanged)
    }

    /// A video's or audio's source in an HTML block is a file reference like an image's; one written inline in a
    /// paragraph, kept there as literal text, isn't rewritten but is reported.
    @Test
    func rewritesVideoAndAudioSources() {
        let markdown = "<video controls>\n  <source src=\"clip.mp4\" type=\"video/mp4\">\n</video>\n\n"
            + "<audio src='talk.m4a'>\n</audio>\n\nInline: <audio src=\"aside.m4a\"></audio>\n"
        let mapping = ["clip.mp4": "../clip.mp4", "talk.m4a": "../talk.m4a", "aside.m4a": "../aside.m4a"]
        let result = rewritten(markdown, mapping)
        #expect(result.skipped == ["aside.m4a"])
        #expect(String(utf8: result.bytes) == markdown.replacingOccurrences(of: "\"clip.mp4\"", with: "\"../clip.mp4\"")
            .replacingOccurrences(of: "'talk.m4a'", with: "'../talk.m4a'"))
    }

    /// A destination on the line after its `](` or `]:`, as CommonMark allows, is rewritten in place.
    @Test
    func rewritesDestinationsOnTheNextLine() {
        let markdown = "![x](\n  a.png) and [r].\n\n> [r]:\n>   a.png\n"
        let result = rewritten(markdown, ["a.png": "b.png"])
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "![x](\n  b.png) and [r].\n\n> [r]:\n>   b.png\n")
    }

    /// Past the budget for edits tried one at a time, the rest are tried together rather than given up on.
    @Test
    func editsPastTheBudgetAreTriedTogether() {
        let links = (0..<20).map { "[l\($0)](a.md)" }.joined(separator: " ")
        let markdown = "Code: `[x](a.md)`\n\n" + links + "\n"
        let result = MarkdownReferences.rewrite(Array(markdown.utf8), parsed: nil, budget: markdown.utf8.count * 3) { $0 == "a.md" ? "b.md" : nil }
        // The look-alike in code stays, and isn't reported: every real link was rewritten.
        #expect(result.skipped.isEmpty)
        #expect(String(utf8: result.bytes) == "Code: `[x](a.md)`\n\n" + links.replacingOccurrences(of: "a.md", with: "b.md") + "\n")
    }

    @Test
    func writesDestinationsInTheirOwnSyntax() {
        #expect(MarkdownReferences.written("a b(1).png", as: .markdown(angled: false)) == "a%20b\\(1\\).png")
        // A fragment's parentheses read back as written, so a link to one still rewrites.
        let fragment = rewritten("[o](Other.md#a-(b))\n", ["Other.md#a-(b)": "../Other.md#a-(b)"])
        #expect(fragment.skipped.isEmpty)
        #expect(String(utf8: fragment.bytes) == "[o](../Other.md#a-\\(b\\))\n")
        #expect(MarkdownReferences.written("a<b>.png", as: .markdown(angled: true)) == "<a\\<b\\>.png>")
        let decoded = MarkdownReferences.candidates(in: "[a](x\\(1\\).md) [b](&amp;.md)").map(\.destination)
        #expect(decoded == ["x(1).md", "&.md"])
    }

    // MARK: - Moving and copying

    @Test
    func aMovedFileCarriesItsImagesAndKeepsOtherLinks() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "![p](assets/p%201.png)\n\n![s](../shared/s.png)\n\n[o](Other.md) [top](#top) [w](https://x.org)\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        try workspace.write("# Other\n", to: "Notes/Other.md")
        try Self.image(at: "Notes/assets/p 1.png", in: workspace)
        try Self.image(at: "shared/s.png", in: workspace)
        let archive = try workspace.folder("Archive/2026")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(outcome.destination.lastPathComponent == "Trip.md")
        #expect(outcome.unrewritten.isEmpty)
        let expected = "![p](assets/p%201.png)\n\n![s](../../shared/s.png)\n\n[o](../../Notes/Other.md) [top](#top) [w](https://x.org)\n"
        #expect(try contents(of: outcome.destination) == expected)
        // A copy of the image went with it; the original stays for anything else that shows it.
        #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent("assets/p 1.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p 1.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("shared/s.png").path))
    }

    /// A different image already where a carried one would land keeps its name, and the carried one is numbered.
    @Test
    func aMoveNumbersAnImageWhoseNameIsTaken() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        try workspace.write("a different image", to: "Archive/assets/p.png")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(try contents(of: outcome.destination) == "![p](assets/p-2.png)\n")
        #expect(try Data(contentsOf: archive.appendingPathComponent("assets/p-2.png")) == Self.png)
        #expect(try contents(of: archive.appendingPathComponent("assets/p.png")) == "a different image")
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p.png").path))
    }

    @Test
    func aCopyIntoTheSameFolderIsNumberedAndSharesItsImages() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png) [me](Trip.md#plan)\n", to: "Trip.md")
        try Self.image(at: "assets/p.png", in: workspace)

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: workspace.url, mode: .copy, crossesWorkspaces: false))

        #expect(outcome.destination.lastPathComponent == "Trip 2.md")
        #expect(try contents(of: outcome.destination) == "![p](assets/p.png) [me](Trip%202.md#plan)\n")
        #expect(try contents(of: note) == "![p](assets/p.png) [me](Trip.md#plan)\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: workspace.url.appendingPathComponent("assets").path) == ["p.png"])
    }

    @Test
    func aMovedFolderRewritesOnlyWhatPointsOutOfIt() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("![in](img/a.png) [sib](B.md) [out](../Top.md)\n", to: "Trip/A.md")
        try workspace.write("x", to: "Trip/B.md")
        try workspace.write("[t](../../Top.md)\n", to: "Trip/.drafts/x.md")
        try workspace.write("[t](../../../Top.md)\n", to: "Trip/node_modules/pkg/README.md")
        try Self.image(at: "Trip/img/a.png", in: workspace)
        try workspace.write("# Top\n", to: "Top.md")
        let archive = try workspace.folder("Archive")

        let outcome = try AssetAwareMover.transfer(
            .init(item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .move, crossesWorkspaces: false)
        )

        #expect(try contents(of: outcome.destination.appendingPathComponent("A.md")) == "![in](img/a.png) [sib](B.md) [out](../../Top.md)\n")
        // A note in a hidden folder goes along, and keeps its link too.
        #expect(try contents(of: outcome.destination.appendingPathComponent(".drafts/x.md")) == "[t](../../../Top.md)\n")
        // Tools' folders go along untouched.
        #expect(try contents(of: outcome.destination.appendingPathComponent("node_modules/pkg/README.md")) == "[t](../../../Top.md)\n")
        #expect(FileManager.default.fileExists(atPath: outcome.destination.appendingPathComponent("img/a.png").path))
    }

    @Test
    func intoAnotherWorkspaceImagesFromOutsideAreCopiedAndLinksStay() throws {
        let source = try TemporaryFolder()
        let target = try TemporaryFolder()
        defer {
            source.cleanUp()
            target.cleanUp()
        }
        let note = try source.write("![s](<../shared/Sun Set.png>)\n\n[o](../Other.md)\n", to: "Notes/Trip.md")
        try Self.image(at: "shared/Sun Set.png", in: source)

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: target.url, mode: .move, crossesWorkspaces: true))

        #expect(try contents(of: outcome.destination) == "![s](<assets/Sun-Set.png>)\n\n[o](../Other.md)\n")
        #expect(FileManager.default.fileExists(atPath: target.url.appendingPathComponent("assets/Sun-Set.png").path))
        #expect(FileManager.default.fileExists(atPath: source.url.appendingPathComponent("shared/Sun Set.png").path))
        #expect(!FileManager.default.fileExists(atPath: note.path))
    }

    /// Into another workspace, a note takes along the videos, audio, and PDFs it shows, as it does images.
    @Test
    func intoAnotherWorkspaceShownMediaComesAlong() throws {
        let source = try TemporaryFolder()
        let target = try TemporaryFolder()
        defer {
            source.cleanUp()
            target.cleanUp()
        }
        let note = try source.write("![c](clip.mp4)\n\n<audio src=\"../shared/talk.m4a\">\n</audio>\n", to: "Notes/Trip.md")
        try source.write("video", to: "Notes/clip.mp4")
        try source.write("audio", to: "shared/talk.m4a")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: target.url, mode: .move, crossesWorkspaces: true))

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination) == "![c](clip.mp4)\n\n<audio src=\"assets/talk.m4a\">\n</audio>\n")
        #expect(try contents(of: target.url.appendingPathComponent("clip.mp4")) == "video")
        #expect(try contents(of: target.url.appendingPathComponent("assets/talk.m4a")) == "audio")
    }

    @Test
    func refusesAFolderIntoItselfAndLeavesAMoveInPlaceAlone() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let folder = try workspace.folder("Trip")
        let inner = try workspace.folder("Trip/Days")
        let note = try workspace.write("x", to: "Trip/Note.md")

        #expect(throws: FileOperationError.intoItself) {
            try AssetAwareMover.transfer(.init(item: folder, folder: inner, mode: .move, crossesWorkspaces: false))
        }
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: folder, mode: .move, crossesWorkspaces: false))
        #expect(outcome.destination == note)
        #expect(try contents(of: note) == "x")
    }

    /// An image reached through a folder linked in from elsewhere is referenced where it is, not copied.
    @Test
    func aMoveNeverCarriesImagesThroughALinkedFolder() throws {
        let workspace = try TemporaryFolder()
        let elsewhere = try TemporaryFolder()
        defer {
            workspace.cleanUp()
            elsewhere.cleanUp()
        }
        try Self.image(at: "p.png", in: elsewhere)
        let note = try workspace.write("![p](assets/p.png)\n", to: "Notes/Trip.md")
        try FileManager.default.createSymbolicLink(at: workspace.url.appendingPathComponent("Notes/assets"), withDestinationURL: elsewhere.url)
        let archive = try workspace.folder("Archive")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(FileManager.default.fileExists(atPath: elsewhere.url.appendingPathComponent("p.png").path))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Notes/assets/p.png").path))
        #expect(try contents(of: outcome.destination) == "![p](../Notes/assets/p.png)\n")
    }

    /// A folder moved into another workspace takes copies of the images its notes show from outside it.
    @Test
    func aFolderIntoAnotherWorkspaceCopiesImagesFromOutsideIt() throws {
        let source = try TemporaryFolder()
        let target = try TemporaryFolder()
        defer {
            source.cleanUp()
            target.cleanUp()
        }
        try source.write("![s](../shared/s.png)\n\n![i](../Other/assets/image.png)\n", to: "Trip/A.md")
        try Self.image(at: "shared/s.png", in: source)
        try Self.image(at: "Other/assets/image.png", in: source)
        // The folder brings an image of that name itself; the one from outside takes a numbered name beside it.
        try source.write("the folder's own", to: "Trip/assets/image.png")

        let outcome = try AssetAwareMover.transfer(
            .init(item: source.url.appendingPathComponent("Trip"), folder: target.url, mode: .move, crossesWorkspaces: true)
        )

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination.appendingPathComponent("A.md")) == "![s](assets/s.png)\n\n![i](assets/image-2.png)\n")
        #expect(try contents(of: outcome.destination.appendingPathComponent("assets/image.png")) == "the folder's own")
        #expect(FileManager.default.fileExists(atPath: outcome.destination.appendingPathComponent("assets/s.png").path))
    }

    /// A tag keeps its spacing and line breaks; a name with a narrow no-break space, as screenshots have, is encoded as
    /// UTF-8; and a folder numbered on a clash fixes paths that climb out of it and back in.
    @Test
    func rewritesKeepTagsAndEncodeNamesAndFollowANumberedFolder() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let shot = "Shot 10.00\u{202F}AM.png"
        let markdown = "<img\n  src=\"../\(shot)\"\n  width=\"300\">\n\n![s](../Shot%2010.00%E2%80%AFAM.png) [b](../Trip/B.md)\n"
        try workspace.write(markdown, to: "Trip/A.md")
        try workspace.write("b", to: "Trip/B.md")
        try Self.image(at: shot, in: workspace)
        let archive = try workspace.folder("Archive")
        try workspace.write("taken", to: "Archive/Trip/B.md")

        let outcome = try AssetAwareMover.transfer(
            .init(item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .move, crossesWorkspaces: false)
        )

        #expect(outcome.destination.lastPathComponent == "Trip 2")
        #expect(outcome.unrewritten.isEmpty)
        let encoded = "../../Shot%2010.00%E2%80%AFAM.png"
        let expected = "<img\n  src=\"\(encoded)\"\n  width=\"300\">\n\n![s](\(encoded)) [b](B.md)\n"
        #expect(try contents(of: outcome.destination.appendingPathComponent("A.md")) == expected)
    }

    /// An `<img>` after a `<style>` merely mentioned in code is still found and rewritten.
    @Test
    func aTagAfterAStyleMentionedInCodeIsRewritten() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "Set `<style>` first.\n\n<img src=\"assets/p.png\"> inline.\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        try workspace.write("a different image", to: "Archive/assets/p.png")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination) == markdown.replacingOccurrences(of: "assets/p.png", with: "assets/p-2.png"))
    }

    /// A note that is a symbolic link moves as the link; the note it leads to is never rewritten.
    @Test
    func aLinkedNoteMovesAsALinkAndItsTargetStaysAsWritten() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let real = try workspace.write("[o](Other.md)\n", to: "Notes/Real.md")
        try workspace.write("# Other\n", to: "Notes/Other.md")
        let alias = workspace.url.appendingPathComponent("Notes/Alias.md")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let archive = try workspace.folder("Archive/2026")

        for mode in [AssetAwareMover.Mode.copy, .move] {
            let outcome = try AssetAwareMover.transfer(.init(item: alias, folder: archive, mode: mode, crossesWorkspaces: false))
            #expect(outcome.unrewritten.isEmpty)
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: outcome.destination.path) == real.path)
        }
        #expect(try contents(of: real) == "[o](Other.md)\n")
    }

    /// A link to a moved folder itself follows the folder to its numbered name.
    @Test
    func aLinkToTheMovedFolderItselfFollowsItsNewName() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("[up](../Trip) [b](../trip/B.md)\n", to: "Trip/A.md")
        try workspace.write("b", to: "Trip/B.md")
        let archive = try workspace.folder("Archive")
        _ = try workspace.folder("Archive/Trip")

        let outcome = try AssetAwareMover.transfer(
            .init(item: workspace.url.appendingPathComponent("Trip"), folder: archive, mode: .move, crossesWorkspaces: false)
        )

        #expect(outcome.destination.lastPathComponent == "Trip 2")
        // A path into it written in another case climbs back through its new name too.
        #expect(try contents(of: outcome.destination.appendingPathComponent("A.md")) == "[up](.) [b](B.md)\n")
    }

    /// A transfer that fails after copying images removes its copies and the folders it made for them, but keeps a
    /// folder that something else put a file in meanwhile.
    @Test
    func aFailedTransferRemovesOnlyWhatItMade() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let archive = try workspace.folder("Archive")
        // A folder Markneat can't take the note out of: the images copy, then the move fails.
        let notes = workspace.url.appendingPathComponent("Notes")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: notes.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: notes.path) }

        #expect(throws: (any Error).self) {
            try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)

        let kept = try workspace.folder("Made/Kept")
        try workspace.write("pasted", to: "Made/Kept/other.png")
        let copy = try workspace.write("copy", to: "Made/copy.png")
        TransferPlan.removeCreated([workspace.url.appendingPathComponent("Made"), kept, copy])
        #expect(try contents(of: kept.appendingPathComponent("other.png")) == "pasted")
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    // MARK: - Copying folders in and out

    @Test
    func copiesAFoldersNotesButNotHiddenFilesToolsOrLinks() async throws {
        let folder = try TemporaryFolder()
        let destination = try TemporaryFolder()
        defer {
            folder.cleanUp()
            destination.cleanUp()
        }
        try folder.write("# A\n", to: "A.md")
        try folder.write("b", to: "Sub/B.txt")
        try folder.write("{}", to: ".obsidian/app.json")
        try folder.write("x", to: "node_modules/pkg/index.js")
        _ = try folder.folder("Empty")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("Link.md").path, withDestinationPath: "/etc/hosts")

        let inventory = try await FolderCopier.inventory(of: folder.url)
        #expect(Set(inventory.files.map(\.path)) == ["A.md", "Sub/B.txt"])
        #expect(Set(inventory.folders) == ["Sub", "Empty"])

        let progress = ProgressLog()
        let copy = destination.url.appendingPathComponent("Copy")
        try await FolderCopier.copy(inventory, from: folder.url, into: copy) { progress.record($0) }
        #expect(try contents(of: copy.appendingPathComponent("Sub/B.txt")) == "b")
        #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent("Empty").path))
        #expect(!FileManager.default.fileExists(atPath: copy.appendingPathComponent(".obsidian").path))
        #expect(progress.values.last == 1)
    }

    @Test
    func aCancelledCopyStopsBetweenFiles() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        for index in 0..<20 {
            try folder.write("\(index)", to: "Note \(index).md")
        }
        let inventory = try await FolderCopier.inventory(of: folder.url)
        let source = folder.url
        let destination = source.appendingPathComponent("Copy")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await FolderCopier.copy(inventory, from: source, into: destination) { _ in }
        }
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @MainActor
    @Test
    func anImportBecomesAWorkspaceAndAnAbandonedOneIsRemoved() throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let registry = InternalWorkspaceRegistry(profile: profile)
        let staged = registry.newImportFolder()
        let abandoned = registry.newImportFolder()
        for folder in [staged, abandoned] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("# Hi\n".utf8).write(to: staged.appendingPathComponent("Hi.md"))

        let imported = try registry.create(named: "notes", adopting: staged)
        #expect(imported.name == "notes 2")
        let folder = try #require(registry.directory(for: imported.id))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Hi.md").path))

        let relaunched = InternalWorkspaceRegistry(profile: profile)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(relaunched.workspaces.map(\.name) == ["Notes", "notes 2"])
    }
}

/// Progress reports from a copy, which may arrive on any thread.
private final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var reported: [Double] = []

    var values: [Double] {
        lock.withLock { reported }
    }

    func record(_ value: Double) {
        lock.withLock { reported.append(value) }
    }
}
