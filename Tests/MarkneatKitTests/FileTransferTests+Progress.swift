import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Sidebar moves and copies that take a while: what a copy takes along, file by file (`FolderCopier.Contents.everything`),
/// how they count their work, and stopping them until their item goes (`AssetAwareMover.Request.progress`).
extension FileTransferTests {
    /// A folder copies with everything Finder's copy keeps: hidden files and tools' folders, a package's insides, a
    /// folder that can't be written to with its file, and each folder's tags; its symbolic links each lead where they
    /// did, re-aimed where a path climbing out of the folder (or back in by its name) no longer would.
    @Test
    func aCopiedFolderKeepsEverythingAndItsLinksLeadWhereTheyDid() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trips/A.md")
        try workspace.write("[core]", to: "Trips/.git/config")
        try workspace.write("", to: "Trips/.DS_Store")
        try workspace.write("x", to: "Trips/node_modules/pkg/index.js")
        try workspace.write("p", to: "Trips/Map.bundle/Contents/x")
        try workspace.write("kept", to: "Trips/Locked/kept.txt")
        try workspace.write("# S\n", to: "Shared/S.md")
        let trips = workspace.url.appendingPathComponent("Trips")
        let links = ["Out.md": "../Shared/S.md", "In.md": "A.md", "Back.md": "../Trips/A.md", "Absolute": "/etc/hosts"]
        for (name, target) in links {
            try FileManager.default.createSymbolicLink(atPath: trips.appendingPathComponent(name).path, withDestinationPath: target)
        }
        #expect(setxattr(trips.path, "com.apple.metadata:_kMDItemUserTags", "x", 1, 0, 0) == 0)
        let locked = trips.appendingPathComponent("Locked")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        let copy = try workspace.folder("Archive").appendingPathComponent("Trips")
        defer {
            for folder in [locked, copy.appendingPathComponent("Locked")] {
                try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            }
        }

        let progress = CopyProgress()
        let outcome = try AssetAwareMover.transfer(.init(
            item: trips, folder: copy.deletingLastPathComponent(), mode: .copy, crossesWorkspaces: false, progress: progress
        ))

        #expect(outcome.destination.path == copy.path)
        for path in [".git/config", ".DS_Store", "node_modules/pkg/index.js", "Map.bundle/Contents/x"] {
            #expect(FileManager.default.fileExists(atPath: copy.appendingPathComponent(path).path), "\(path)")
        }
        #expect(try contents(of: copy.appendingPathComponent("Locked/kept.txt")) == "kept")
        let mode = try FileManager.default.attributesOfItem(atPath: copy.appendingPathComponent("Locked").path)[.posixPermissions] as? Int
        #expect(mode == 0o555)
        #expect(getxattr(copy.path, "com.apple.metadata:_kMDItemUserTags", nil, 0, 0, 0) == 1)
        let copied = try links.keys.map { ($0, try FileManager.default.destinationOfSymbolicLink(atPath: copy.appendingPathComponent($0).path)) }
        #expect(Dictionary(uniqueKeysWithValues: copied) == [
            "Out.md": "../../Shared/S.md", "In.md": "A.md", "Back.md": "../Trips/A.md", "Absolute": "/etc/hosts"
        ])
        // Beside its original, the link climbing back in by the folder's name leads to the copy's note.
        let beside = try AssetAwareMover.transfer(.init(item: trips, folder: workspace.url, mode: .copy, crossesWorkspaces: false))
        let besideLocked = beside.destination.appendingPathComponent("Locked")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: besideLocked.path) }
        #expect(beside.destination.lastPathComponent == "Trips 2")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: beside.destination.appendingPathComponent("Back.md").path) == "A.md")
        // Every byte read, copied, and rewritten is counted, and once it's done, Cancel no longer stops it.
        let (done, total) = progress.takeReport()
        #expect(total > 0 && done == total)
        progress.cancel()
        #expect(progress.isCommitted && !progress.isCancelled)
    }

    /// Cancelled before its item goes, a transfer changes nothing: not while its notes are read, nor part way through a
    /// folder's copy, waiting on a file a cloud provider downloads, whose copy goes.
    @MainActor
    @Test
    func aCancelledTransferLeavesEverythingAsItWas() async throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png)\n", to: "Trips/A.md")
        try Self.image(at: "Trips/p.png", in: workspace)
        let trips = note.deletingLastPathComponent()
        let archive = try workspace.folder("Archive")
        let before = AssetAwareMover.tree(of: workspace.url)

        let cancelled = CopyProgress()
        cancelled.cancel()
        for mode in [AssetAwareMover.Mode.move, .copy] {
            #expect(throws: CancellationError.self) {
                try AssetAwareMover.transfer(.init(item: trips, folder: archive, mode: mode, crossesWorkspaces: false, progress: cancelled))
            }
        }
        #expect(AssetAwareMover.tree(of: workspace.url) == before)

        let hold = HeldReads(of: trips.appendingPathComponent("p.png"))
        defer { hold.stop() }
        let progress = CopyProgress()
        let request = AssetAwareMover.Request(item: trips, folder: archive, mode: .copy, crossesWorkspaces: false, progress: progress)
        let copying = Task.detached { try AssetAwareMover.transfer(request) }
        try await waitUntil { hold.state.holding == 1 }
        progress.cancel()
        hold.letGo()
        await #expect(throws: CancellationError.self) { try await copying.value }
        #expect(AssetAwareMover.tree(of: workspace.url) == before)

        // So too for a file copied by itself.
        let image = CopyProgress()
        let file = AssetAwareMover.Request(
            item: trips.appendingPathComponent("p.png"), folder: archive, mode: .copy, crossesWorkspaces: false, progress: image
        )
        let copyingFile = Task.detached { try AssetAwareMover.transfer(file) }
        try await waitUntil { hold.state.holding == 2 }
        image.cancel()
        hold.letGo()
        await #expect(throws: CancellationError.self) { try await copyingFile.value }
        #expect(AssetAwareMover.tree(of: workspace.url) == before)
    }

    /// Cancelled while it reads its notes, a transfer reads no more of them.
    @MainActor
    @Test
    func aTransferCancelledWhileReadingItsNotesReadsNoMore() async throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let notes = try ["A", "B", "C"].map { try workspace.write("x\n", to: "Trips/\($0).md") }
        let holds = notes.map { HeldReads(of: $0) }
        defer { holds.forEach { $0.stop() } }
        let progress = CopyProgress()
        let request = AssetAwareMover.Request(
            item: workspace.url.appendingPathComponent("Trips"), folder: try workspace.folder("Archive"), mode: .move, crossesWorkspaces: false,
            progress: progress
        )

        let moving = Task.detached { try AssetAwareMover.transfer(request) }
        try await waitUntil { holds.map(\.state.holding).reduce(0, +) == 1 }
        progress.cancel()
        holds.forEach { $0.letGo() }
        await #expect(throws: CancellationError.self) { try await moving.value }
        #expect(progress.takeReport().copied == 2)
    }

    /// A note's images moved ahead of it go back, and its copies go, once it's cancelled before it moves itself.
    @MainActor
    @Test
    func aMoveCancelledAfterItsImagesPutsThemBack() async throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let note = try workspace.write("![p](p.png) ![q](q.png)\n", to: "Trips/A.md")
        try Self.image(at: "Trips/p.png", in: workspace)
        try Data([1, 2, 3]).write(to: workspace.write("", to: "Trips/q.png"))
        try workspace.write("![q](Trips/q.png)\n", to: "Other.md")
        let archive = try workspace.folder("Archive")
        let before = AssetAwareMover.tree(of: workspace.url)
        // `p.png` moves with the note, and `q.png`, which another note shows, is copied, before the note goes.
        let hold = HeldReads(of: workspace.url.appendingPathComponent("Trips/p.png"), writes: true)
        defer { hold.stop() }
        let progress = CopyProgress()
        let request = AssetAwareMover.Request(
            item: note, folder: archive, mode: .move, crossesWorkspaces: false, root: workspace.url, progress: progress
        )

        let moving = Task.detached { try AssetAwareMover.transfer(request) }
        try await waitUntil { hold.state.holding == 1 }
        progress.cancel()
        hold.letGo()
        await #expect(throws: CancellationError.self) { try await moving.value }
        #expect(AssetAwareMover.tree(of: workspace.url) == before)
    }

    /// A move to another volume copies, then removes the original, counting what it copies; cancelled before, as while
    /// an app holds a file inside, it leaves the original and no copy.
    @MainActor
    @Test
    func aMoveAcrossVolumesCopiesThenRemovesTheOriginal() async throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trips/A.md")
        try workspace.write("hidden", to: "Trips/.drafts/B.md")
        let trips = workspace.url.appendingPathComponent("Trips")
        try FileManager.default.createSymbolicLink(atPath: trips.appendingPathComponent("Out.md").path, withDestinationPath: "../Shared/S.md")
        let landing = try workspace.folder("Other").appendingPathComponent("Trips")
        let before = AssetAwareMover.tree(of: trips)

        let hold = HeldReads(of: trips.appendingPathComponent("A.md"), writes: true)
        let cancelled = CopyProgress()
        let moving = Task.detached { try CoordinatedFiles.move(trips, to: landing, progress: cancelled, acrossVolumes: true) }
        try await waitUntil { hold.state.holding == 1 }
        cancelled.cancel()
        hold.letGo()
        await #expect(throws: CancellationError.self) { try await moving.value }
        hold.stop()
        #expect(AssetAwareMover.tree(of: trips) == before)
        #expect(!FileManager.default.fileExists(atPath: landing.path))

        let progress = CopyProgress()
        try CoordinatedFiles.move(trips, to: landing, progress: progress, acrossVolumes: true)
        #expect(!FileManager.default.fileExists(atPath: trips.path))
        #expect(try contents(of: landing.appendingPathComponent(".drafts/B.md")) == "hidden")
        // As written, as a move on one volume leaves it, so moving back finds it leading where it did.
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: landing.appendingPathComponent("Out.md").path) == "../Shared/S.md")
        #expect(progress.takeReport().copied == 10)
        #expect(progress.isCommitted)
    }

    /// A folder copy that can't read a folder inside fails, as Finder's does, leaving no copy, rather than leaving that
    /// folder's files out without a word.
    @Test
    func aCopyOfAFolderItCantReadAllOfFails() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        try workspace.write("# A\n", to: "Trips/A.md")
        try workspace.write("secret", to: "Trips/Private/B.txt")
        let closed = workspace.url.appendingPathComponent("Trips/Private")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }
        let archive = try workspace.folder("Archive")

        #expect(throws: (any Error).self) {
            try AssetAwareMover.transfer(.init(item: closed.deletingLastPathComponent(), folder: archive, mode: .copy, crossesWorkspaces: false))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: archive.path).isEmpty)
    }

    /// A copy cancelled as it commits goes, even holding a folder that can't be written to, whose attributes it takes on
    /// only after.
    @Test
    func aCopyCancelledAsItCommitsGoesWhole() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let locked = try workspace.folder("Locked")
        _ = try workspace.folder("Locked/Sub")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let copy = workspace.url.appendingPathComponent("Copy")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: copy.path) }
        let progress = CopyProgress()
        progress.cancel()

        #expect(throws: CancellationError.self) {
            try FolderCopier.copy(try FolderCopier.scan(locked, contents: .everything), from: locked, into: copy, progress: progress, commits: true)
        }
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }

    /// Committed, a progress no longer cancels; cancelled first, it won't commit.
    @Test
    func aProgressCommitsOnlyUncancelled() {
        let committed = CopyProgress()
        #expect(committed.commit())
        committed.cancel()
        #expect(!committed.isCancelled)
        let cancelled = CopyProgress()
        cancelled.cancel()
        #expect(!cancelled.commit())
        #expect(cancelled.isCancelled && !cancelled.isCommitted)
    }

    /// Links following a move count each note they look at, out of all of them.
    @Test
    func followingLinksCountsEachNote() throws {
        let workspace = try TemporaryFolder()
        defer { workspace.cleanUp() }
        let notes = try (0..<3).map { try workspace.write("[a](Trips/A.md)\n", to: "Note \($0).md") }
        let old = try workspace.write("# A\n", to: "Trips/A.md")
        let new = workspace.url.appendingPathComponent("A.md")
        try FileManager.default.moveItem(at: old, to: new)
        let progress = CopyProgress()

        let outcome = LinkFollower.follow(from: old, to: new, in: notes, rewrites: nil, progress: progress)

        #expect(outcome.followed.count == 3)
        #expect(progress.takeReport() == (3, 3))
    }
}
