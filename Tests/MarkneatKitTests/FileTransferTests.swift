import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Moving and copying files with their references kept (`AssetAwareMover`, `MarkdownReferences`), and copying folders
/// in and out of iCloud workspaces (`FolderCopier`).
struct FileTransferTests {
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3])

    static func image(at path: String, in folder: TemporaryFolder) throws {
        try png.write(to: folder.write("", to: path))
    }

    func rewritten(_ markdown: String, _ mapping: [String: String]) -> MarkdownReferences.Rewrite {
        MarkdownReferences.rewrite(Array(markdown.utf8)) { mapping[$0] }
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

    /// The images a picture's `srcset` URLs show go with a note, as its `src` image does, and the rest are re-aimed.
    @Test
    func aMovedFileCarriesItsSrcsetImages() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let markdown = "<picture>\n  <source media=\"(prefers-color-scheme: dark)\" srcset=\"dark.png, dark@2x.png 2x\">\n"
            + "  <img src=\"light.png\" srcset=\"../shared/light@2x.png 2x\">\n</picture>\n"
        let note = try workspace.write(markdown, to: "Notes/Trip.md")
        for path in ["Notes/dark.png", "Notes/dark@2x.png", "Notes/light.png", "shared/light@2x.png"] {
            try Self.image(at: path, in: workspace)
        }
        let archive = try workspace.folder("Archive/2026")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: archive, mode: .move, crossesWorkspaces: false))

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination) == markdown.replacingOccurrences(of: "../shared/", with: "../../shared/"))
        for name in ["dark.png", "dark@2x.png", "light.png"] {
            #expect(FileManager.default.fileExists(atPath: archive.appendingPathComponent(name).path))
        }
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
        let note = try source.write(
            "![c](clip.mp4)\n\n<audio src=\"../shared/talk.m4a\">\n</audio>\n\nAlso: <audio src=\"../shared/aside.m4a\"></audio>\n",
            to: "Notes/Trip.md"
        )
        try source.write("video", to: "Notes/clip.mp4")
        try source.write("audio", to: "shared/talk.m4a")
        try source.write("aside", to: "shared/aside.m4a")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: target.url, mode: .move, crossesWorkspaces: true))

        #expect(outcome.unrewritten.isEmpty)
        #expect(try contents(of: outcome.destination)
            == "![c](clip.mp4)\n\n<audio src=\"assets/talk.m4a\">\n</audio>\n\nAlso: <audio src=\"assets/aside.m4a\"></audio>\n")
        #expect(try contents(of: target.url.appendingPathComponent("clip.mp4")) == "video")
        #expect(try contents(of: target.url.appendingPathComponent("assets/talk.m4a")) == "audio")
        #expect(try contents(of: target.url.appendingPathComponent("assets/aside.m4a")) == "aside")
    }

    /// An image already inside the folder a note moves into is pointed at where it is, not copied into a mirror path.
    @Test
    func aNoteMovedTowardItsImagesPointsAtThem() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![a](Trips/2024/a.png) ![b](assets/b.png)\n", to: "Index.md")
        try Self.image(at: "Trips/2024/a.png", in: workspace)
        try Self.image(at: "assets/b.png", in: workspace)
        let trips = workspace.url.appendingPathComponent("Trips")

        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: trips, mode: .move, crossesWorkspaces: false))

        #expect(try contents(of: outcome.destination) == "![a](2024/a.png) ![b](assets/b.png)\n")
        #expect(!FileManager.default.fileExists(atPath: trips.appendingPathComponent("Trips").path))
        #expect(FileManager.default.fileExists(atPath: trips.appendingPathComponent("assets/b.png").path))
    }

    /// A destination that's gone isn't made again: the transfer fails and nothing moves.
    @Test
    func refusesADestinationThatIsGone() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](assets/p.png)\n", to: "Notes/Trip.md")
        try Self.image(at: "Notes/assets/p.png", in: workspace)
        let gone = workspace.url.appendingPathComponent("Gone/Deeper")

        #expect(throws: CocoaError.self) {
            try AssetAwareMover.transfer(.init(item: note, folder: gone, mode: .move, crossesWorkspaces: false))
        }
        #expect(!FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Gone").path))
        #expect(FileManager.default.fileExists(atPath: note.path))

        // A folder linked in from elsewhere still takes it.
        let linked = workspace.url.appendingPathComponent("Linked")
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: try workspace.folder("Elsewhere"))
        let outcome = try AssetAwareMover.transfer(.init(item: note, folder: linked, mode: .move, crossesWorkspaces: false))
        #expect(FileManager.default.fileExists(atPath: workspace.url.appendingPathComponent("Elsewhere/Trip.md").path))
        #expect(outcome.unrewritten.isEmpty)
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

    /// A note that's a relative symbolic link still leads to its note from wherever it's moved or copied.
    @Test
    func aRelativeLinkStillLeadsToItsNoteFromItsNewPlace() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# Real\n", to: "Notes/Real.md")
        let alias = workspace.url.appendingPathComponent("Notes/Alias.md")
        try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: "Real.md")
        let archive = try workspace.folder("Archive/2026")

        let copied = try AssetAwareMover.transfer(.init(item: alias, folder: archive, mode: .copy, crossesWorkspaces: false))
        let moved = try AssetAwareMover.transfer(.init(item: alias, folder: archive, mode: .move, crossesWorkspaces: false))

        for outcome in [copied, moved] {
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: outcome.destination.path) == "../../Notes/Real.md")
            #expect(try contents(of: outcome.destination) == "# Real\n")
        }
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
    func copiesAFoldersNotesButNotToolsFilesOrLinks() async throws {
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
        try folder.write("[core]", to: ".git/config")
        try folder.write("", to: ".DS_Store")
        try folder.write("png", to: ".attachments/p.png")
        try folder.write("p", to: "Map.bundle/Contents/x")
        _ = try folder.folder("Empty")
        try FileManager.default.createSymbolicLink(atPath: folder.url.appendingPathComponent("Link.md").path, withDestinationPath: "/etc/hosts")

        let inventory = try await FolderCopier.inventory(of: folder.url)
        // A hidden folder of images comes along; tools' folders and hidden files don't.
        #expect(Set(inventory.files.map(\.path)) == ["A.md", "Sub/B.txt", ".attachments/p.png", "Map.bundle"])
        #expect(Set(inventory.folders) == ["Sub", "Empty", ".attachments"])

        let progress = ProgressLog()
        let copy = destination.url.appendingPathComponent("Copy")
        try await FolderCopier.copy(inventory, from: folder.url, into: copy) { progress.record($0) }
        #expect(try contents(of: copy.appendingPathComponent("Sub/B.txt")) == "b")
        #expect(try contents(of: copy.appendingPathComponent("Map.bundle/Contents/x")) == "p")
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

        // With its list lost too, so the workspace comes back as the ID its folder records.
        try FileManager.default.removeItem(at: profile.workspaceRegistryURL)
        let relaunched = InternalWorkspaceRegistry(profile: profile)
        #expect(!FileManager.default.fileExists(atPath: abandoned.path))
        #expect(relaunched.workspaces.map(\.name) == ["Notes", "notes 2"])
        #expect(relaunched.workspace(imported.id) == imported)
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
