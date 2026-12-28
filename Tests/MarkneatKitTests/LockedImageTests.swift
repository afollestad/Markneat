import Foundation
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

/// Locked notes' images: which are sealed with a note, and what reads, copies, and brings them in.
@Suite
struct LockedImageTests {
    private static let key = NoteKey.unstretched()
    private static let png = Data("png".utf8)
    private let key = Self.key
    private let keys = NoteKeyring(Self.key)
    private let folder: TemporaryFolder

    init() throws {
        folder = try TemporaryFolder()
    }

    private func image(_ path: String) throws -> URL {
        let url = try folder.write("", to: path)
        try Self.png.write(to: url)
        return url
    }

    private func locked(_ text: String, _ path: String) throws -> URL {
        let url = try folder.write(text, to: path)
        try MarkdownFileStore.lock(url, with: key)
        return url
    }

    private func isSealed(_ url: URL) throws -> Bool {
        let data = try Data(contentsOf: url)
        guard LockedImageEnvelope.isLocked(data) else {
            #expect(data == Self.png)
            return false
        }
        #expect(try LockedImageEnvelope.open(data, with: key) == Self.png)
        return true
    }

    @Test
    func lockingSealsTheImagesOnlyLockedNotesShow() throws {
        defer { folder.cleanUp() }
        let own = try image("Notes/assets/own one.png")
        let above = try image("attachments/above.png")
        let both = try image("Notes/assets/both.png")
        let plain = try image("Notes/assets/plain.png")
        let unshown = try image("Notes/assets/unshown.png")
        let pdf = try image("Notes/assets/form.pdf")
        _ = try locked("![](assets/both.png)", "Notes/Other.md")
        try folder.write("![](assets/plain.png)", to: "Notes/Plain.md")
        let text = "![](assets/own%20one.png) <img src=\"../attachments/above.png\"> ![](assets/both.png) ![](assets/plain.png)\n\n"
            + "![](assets/form.pdf) ![](assets/gone.png) ![](https://example.com/a.png)\n"
        let note = try folder.write(text, to: "Notes/Trip.md")

        let images = try AssetAwareMover.lockableImages(of: note, in: folder.url, unsaved: [], keys: nil)
        #expect(Set(images.sealed) == [own, above, both])
        #expect(images.readable == [plain])
        // Before the note itself is locked, nothing is sealed.
        #expect(try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: keys).isEmpty)
        #expect(try !isSealed(own))

        try MarkdownFileStore.lock(note, with: key)
        #expect(throws: MarkdownFileError.locked) {
            try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: NoteKeyring())
        }
        #expect(try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: keys) == [plain])
        for sealed in [own, above, both] {
            #expect(try isSealed(sealed))
        }
        for readable in [plain, unshown, pdf] {
            #expect(try !isSealed(readable))
        }

        // Once the plain note goes, the next unlock seals what it showed, and leaves the others' bytes alone.
        let before = try Data(contentsOf: own)
        try FileManager.default.removeItem(at: folder.url.appendingPathComponent("Notes/Plain.md"))
        #expect(try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: keys).isEmpty)
        #expect(try isSealed(plain))
        #expect(try Data(contentsOf: own) == before)
    }

    @Test
    func anImageANoteItCantReadMayShowStaysReadable() throws {
        defer { folder.cleanUp() }
        let own = try image("own.png")
        let note = try locked("![](own.png)", "Trip.md")
        let other = try folder.write("Hi", to: "Other.md")
        #expect(try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [other], keys: keys) == [own])
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: other.path)
        #expect(try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: keys) == [own])
        #expect(try !isSealed(own))
    }

    @Test
    func anImageThatIsALinkOrOutsideTheWorkspaceStaysReadable() throws {
        defer { folder.cleanUp() }
        let outside = try image("Pictures/outside.png")
        let target = try image("Notes/target.png")
        let link = folder.url.appendingPathComponent("Notes/link.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "target.png")
        let note = try locked("![](../Pictures/outside.png) ![](link.png)", "Notes/Trip.md")
        let root = folder.url.appendingPathComponent("Notes")
        #expect(try Set(AssetAwareMover.sealImages(of: note, in: root, unsaved: [], keys: keys)) == [outside, link])
        #expect(try !isSealed(outside))
        #expect(try !isSealed(target))
    }

    @Test
    func removingTheLockOpensTheNotesImages() throws {
        defer { folder.cleanUp() }
        let own = try image("own.png")
        let other = try image("other.png")
        try LockedImageEnvelope.seal(Self.png, with: .unstretched(salt: 2)).write(to: other)
        try folder.write("", to: "empty.png")
        let note = try locked("![](own.png) ![](other.png) ![](empty.png)", "Trip.md")
        try AssetAwareMover.sealImages(of: note, in: folder.url, unsaved: [], keys: keys)
        #expect(try AssetAwareMover.openImages(of: note, in: folder.url, keys: keys).isEmpty)
        #expect(try isSealed(own))

        try MarkdownFileStore.removeLock(note, keys: keys)
        #expect(try AssetAwareMover.openImages(of: note, in: folder.url, keys: keys) == [other])
        #expect(try !isSealed(own))
        #expect(LockedImageEnvelope.isLocked(other))

        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: own.path)
        #expect(try Set(AssetAwareMover.openImages(of: note, in: folder.url, keys: keys)) == [own, other])
    }

    @Test
    func anImageIsSealedAlikeOnEveryDevice() throws {
        defer { folder.cleanUp() }
        let sealed = try LockedImageEnvelope.seal(Self.png, with: key)
        #expect(try LockedImageEnvelope.seal(Self.png, with: key) == sealed)
        // One nonce for two contents would give both away.
        let nonce = { (data: Data) in String(bytes: data.dropFirst(8).prefix { $0 != 0x0A }, encoding: .utf8) }
        #expect(try nonce(LockedImageEnvelope.seal(Data("other".utf8), with: key)) != nonce(sealed))
    }

    @Test
    func imagesBroughtIntoALockedNoteAreSealed() throws {
        defer { folder.cleanUp() }
        let photo = try image("Pictures/photo.png")
        let form = try image("Pictures/form.pdf")
        let notes = try folder.folder("Notes")
        let file = { (imported: AssetImporter.Imported) in notes.appendingPathComponent(imported.source) }

        let progress = CopyProgress()
        let copied = try AssetImporter.importFile(photo, into: notes, key: key, progress: progress)
        #expect(copied.source == "assets/photo.png")
        #expect(try isSealed(file(copied)))
        #expect(try !isSealed(photo))
        let pasted = try AssetImporter.importData(Self.png, named: "sketch", pathExtension: "png", into: notes, key: key)
        #expect(try isSealed(file(pasted)))
        #expect(try !isSealed(file(AssetImporter.importFile(form, into: notes, key: key))))
        #expect(try !isSealed(file(AssetImporter.importFile(photo, into: notes))))

        // One sealed already goes as it is, not sealed twice.
        let elsewhere = try folder.folder("Elsewhere")
        let again = try AssetImporter.importFile(file(copied), into: elsewhere, key: key)
        #expect(try Data(contentsOf: elsewhere.appendingPathComponent(again.source)) == Data(contentsOf: file(copied)))

        progress.cancel()
        #expect(throws: CocoaError(.userCancelled)) {
            try AssetImporter.importFile(photo, into: elsewhere, key: key, progress: progress)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.appendingPathComponent("assets").path) == ["photo.png"])
    }

    @Test(arguments: [nil, key])
    func anImportNeverWritesOverANameTakenMeanwhile(key: NoteKey?) throws {
        defer { folder.cleanUp() }
        let photo = try image("Pictures/photo.png")
        let notes = try folder.folder("Notes")
        #expect(throws: (any Error).self) {
            try AssetImporter.importFile(photo, into: notes, claim: NameTaker(), key: key)
        }
        #expect(throws: (any Error).self) {
            try AssetImporter.importData(Self.png, named: "sketch", pathExtension: "png", into: notes, claim: NameTaker(), key: key)
        }
        let assets = notes.appendingPathComponent("assets")
        let kept = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
        #expect(kept == [NameTaker.other, NameTaker.other])
    }

    @Test
    func aLockedNoteMadeReadyToShareSealsItsCopies() throws {
        defer { folder.cleanUp() }
        let shared = try image("shared.png")
        try folder.write("![](shared.png)", to: "Plain.md")
        let note = try locked("![](shared.png)", "Trip.md")
        let copies = try AssetAwareMover.copyForSharing(note, in: folder.url, otherShares: [], rewrites: RewriteExpectations(keys: keys))
        #expect(try isSealed(try #require(copies.files.first)))
        #expect(try !isSealed(shared))
    }

    @Test
    func anExportHoldsLockedImagesOpened() async throws {
        defer { folder.cleanUp() }
        let own = try image("own.png")
        // In the folder its own export writes to.
        let inside = try image("Trip_files/inside.png")
        for image in [own, inside] {
            try LockedImageEnvelope.seal(Self.png, with: key).write(to: image)
        }
        let document = MarkdownParser.parse(SourceBuffer("![a](own.png) ![b](Trip_files/inside.png)\n"))
        let destination = folder.url.appendingPathComponent("Trip.html")
        for _ in 0..<2 {
            try await HTMLExporter.export(document, title: "Trip", css: "", imagesIn: folder.url, keys: keys, to: destination)
            let html = try String(contentsOf: destination, encoding: .utf8)
            #expect(html.contains(#"<img src="Trip_files/own.png" alt="a"> <img src="Trip_files/inside-2.png" alt="b">"#))
        }
        for name in ["own.png", "inside-2.png"] {
            #expect(try !isSealed(folder.url.appendingPathComponent("Trip_files/\(name)")))
        }
        #expect(try isSealed(inside))

        let without = HTMLExporter.page(of: document, title: "Trip", css: "", imagesIn: folder.url, assetsFolder: "Trip_files")
        #expect(without.assets.isEmpty)
        #expect(without.html.contains(#"<img src="own.png" alt="a">"#))
    }
}

/// Another writer's file, there once an import has picked its name.
private struct NameTaker: AssetClaim {
    static let other = Data("other".utf8)

    func holds(_ file: URL) -> Bool { false }
    func nameSuffix() -> String? { "" }
    func reserves(_ file: URL) -> Bool { false }
    func claim(_ file: URL) { try? Self.other.write(to: file) }
    func settle(_ file: URL) {}
}
