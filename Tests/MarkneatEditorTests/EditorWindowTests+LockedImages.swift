import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Images sealed with a locked note: shown and edited with its key, and sealed as they're brought in.
extension EditorWindowTests {
    private static func key() async throws -> (NoteKey, NoteKeyring) {
        let key = try await NoteKey.derive(from: "password", parameters: .random())
        let keys = NoteKeyring()
        keys.add(key)
        return (key, keys)
    }

    @Test
    func aLockedImageIsMeasuredAndLoadsOnlyWithItsKey() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (key, keys) = try await Self.key()
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" width="30" height="20"/>"#.utf8)
        for (name, data, size) in [
            ("a.png", try Self.png(width: 40, height: 30), CGSize(width: 40, height: 30)), ("a.svg", svg, CGSize(width: 30, height: 20))
        ] {
            let file = folder.url.appendingPathComponent(name)
            try LockedImageEnvelope.seal(data, with: key).write(to: file)
            let reference = ImageReference.file(file.standardizedFileURL)
            let shut = ImageStore()
            #expect(shut.naturalSize(of: reference) == nil)
            #expect(await shut.loadNow(reference) == nil)

            let store = ImageStore()
            store.keys = keys
            #expect(store.naturalSize(of: reference) == size)
            #expect(await store.loadNow(reference)?.size == size)
        }
    }

    @Test
    func lockedImagesAreForgottenAsKeysComeAndGo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (key, keys) = try await Self.key()
        let (sealed, plain) = (folder.url.appendingPathComponent("a.png"), folder.url.appendingPathComponent("b.png"))
        try LockedImageEnvelope.seal(Self.png(width: 40, height: 30), with: key).write(to: sealed)
        try Self.png(width: 40, height: 30).write(to: plain)
        let (locked, other) = (ImageReference.file(sealed.standardizedFileURL), ImageReference.file(plain.standardizedFileURL))
        let store = ImageStore()
        store.keys = keys
        #expect(await store.loadNow(locked) != nil)
        #expect(await store.loadNow(other) != nil)
        store.forgetSealed()
        #expect(store.image(for: locked.key) != nil)

        keys.removeAll()
        store.forgetSealed()
        #expect(store.image(for: locked.key) == nil)
        #expect(store.image(for: other.key) != nil)
        #expect(await store.loadNow(locked) == nil)
        #expect(store.goneImage(for: locked.key) == nil)

        keys.add(key)
        store.forgetSealed()
        #expect(store.naturalSize(of: locked) == CGSize(width: 40, height: 30))
        #expect(await store.loadNow(locked) != nil)
    }

    /// As when the note showing it is locked.
    @Test
    func anImageSealedSinceItLoadedIsForgotten() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let url = folder.url.appendingPathComponent("a.png")
        let data = try Self.png(width: 40, height: 30)
        try data.write(to: url)
        let image = ImageReference.file(url.standardizedFileURL)
        let store = ImageStore()
        #expect(await store.loadNow(image) != nil)
        try LockedImageEnvelope.seal(data, with: await Self.key().0).write(to: url)
        let loads = ImageLoads(store)
        store.forgetSealed()
        try await waitUntil { loads.count > 0 && store.image(for: image.key) == nil }
    }

    /// Begun before a relock and ended after it.
    @Test
    func aLockedImageThatLoadsAsTheKeysGoIsDropped() async throws {
        let store = ImageStore()
        let image = ImageDecoder.decode(try Self.png(width: 4, height: 4))
        store.forgetSealed()
        store.finish("late", image, sealedAt: 0)
        #expect(store.image(for: "late") == nil)
        #expect(store.entry(for: "late") == nil)
        store.finish("late", image, sealedAt: 1)
        #expect(store.image(for: "late") != nil)
        // Loading again, larger, as it shows.
        store.keys = try await Self.key().1
        store.forgetSealed()
        store.finish("late", image, sealedAt: 1)
        #expect(store.image(for: "late") == nil)
    }

    @Test
    func aDeletedLockedImageGoesWithTheKeys() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let store = ImageStore()
        store.finish("gone", ImageDecoder.decode(try Self.png(width: 4, height: 4)), stamp: FileStamp.of(folder.url), sealedAt: 0)
        store.finish("gone", nil)
        #expect(store.goneImage(for: "gone") != nil)
        store.forgetSealed()
        #expect(store.goneImage(for: "gone") == nil)
    }

    /// Opened whole to be measured, a large one waits to be off the main actor.
    @Test
    func aLargeLockedImageIsMeasuredOffTheMainActor() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (key, keys) = try await Self.key()
        let file = folder.url.appendingPathComponent("a.png")
        // ImageIO reads past what follows a PNG's end.
        let large = try Self.png(width: 40, height: 30) + Data(count: 5 * 1_024 * 1_024)
        try LockedImageEnvelope.seal(large, with: key).write(to: file)
        let reference = ImageReference.file(file.standardizedFileURL)
        let store = ImageStore()
        store.keys = keys
        #expect(store.naturalSize(of: reference) == nil)
        #expect(await Task.detached { store.naturalSize(of: reference) }.value == CGSize(width: 40, height: 30))
    }

    @Test
    func imagesBroughtIntoALockedFileAreSealedInEitherView() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (key, _) = try await Self.key()
        let png = try Self.png(width: 4, height: 4)
        let opened = { (name: String) in
            try LockedImageEnvelope.open(Data(contentsOf: folder.url.appendingPathComponent("assets/\(name)")), with: key)
        }

        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.controller.noteKey = { key }
        editing.place(0, 7)
        #expect(await editing.list.engine.insert([.data(png, pathExtension: "png")])?.value == true)
        #expect(try opened("image.png") == png)

        let controller = SourceEditorController()
        controller.load("Before after.\n")
        controller.noteKey = { key }
        let host = Self.host(controller, imageDirectory: folder.url)
        defer { host.close() }
        #expect(await controller.textView?.insertImages([.data(png, pathExtension: "png")])?.value == true)
        #expect(try opened("image-2.png") == png)
    }

    /// In a plain note too, which may show a locked note's sketch.
    @Test(arguments: [true, false])
    func aLockedSketchReopensAndItsEditIsSealed(inLockedNote: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let (key, keys) = try await Self.key()
        let assets = try folder.folder("assets")
        let original = try Self.sketch(width: 320, height: 120)
        try LockedImageEnvelope.seal(original.png, with: key).write(to: assets.appendingPathComponent("sketch.png"))
        let editing = Editing("<img src=\"assets/sketch.png\" alt=\"Sketch\" width=\"320\" height=\"120\">\n")
        defer { editing.close() }
        let store = ImageStore()
        store.keys = keys
        editing.list.engine.imageStore = store
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.controller.noteKey = { inLockedNote ? key : nil }
        let edited = try Self.sketch(width: 300, height: 200)
        let canvas = SketchCanvas(answer: edited)
        let edits = SketchEdits()
        editing.controller.drawSketch = { await canvas.draw($0, $1) }
        editing.controller.onEdit = { edits.count += 1 }

        editing.list.engine.editSketch(ImageResizeTarget(
            rect: .zero, leaf: 0, block: editing.document.leaves[0].id, offset: 0, htmlImage: 0, source: "assets/sketch.png", maxWidth: 400
        ))
        try await waitUntil { edits.count == 1 }
        #expect(canvas.opened.first?.editing?.png == original.png)
        #expect(canvas.opened.first?.editing?.isLocked == true)
        let written = try Data(contentsOf: assets.appendingPathComponent("sketch-2.png"))
        #expect(try LockedImageEnvelope.open(written, with: key) == edited.png)
    }
}
