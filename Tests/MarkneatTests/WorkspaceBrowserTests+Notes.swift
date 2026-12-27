import AppKit
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

extension WorkspaceBrowserTests {
    @Test
    func aNoteLockedWhileItShowsIsNotShownUntilItsKeyIsUnlocked() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let keys = app.services.noteKeys
        let root = try notes(in: app, ["Lisbon.md": "# Lisbon\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }

        let key = try await NoteKey.derive(from: "password", parameters: .random())
        try await FileWork.offMain { try MarkdownFileStore.lock(root.appendingPathComponent("Lisbon.md"), with: key) }
        await note.session.checkDisk()
        try await waitUntil { note.isLocked && note.reading == nil }
        #expect(note.headings.isEmpty)

        keys.add(key)
        await note.session.checkDisk()
        try await waitUntil { !note.isLocked && note.reading != nil && note.isEditable }
        await browser.deactivate()
    }

    @Test
    func aNoteReadsAgainAsItChangesOnDisk() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "# Lisbon\n\nTrams.\n"])
        let browser = await browse(app)

        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading?.blocks.count == 2 }
        #expect(note.headings.map(\.title) == ["Lisbon"])
        try coordinatedWrite("# Lisbon\n\nTrams.\n\nTiles.\n", to: root.appendingPathComponent("Lisbon.md"))

        try await waitUntil { note.reading?.blocks.count == 3 }
        await browser.deactivate()
    }

    @Test
    func openingAnotherNoteLetsGoOfTheOneBefore() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md", "Porto.md"])
        let browser = await browse(app)

        let lisbon = try #require(browser.open("Lisbon.md"))
        let porto = try #require(browser.open("Porto.md"))

        #expect(browser.note === porto)
        try await waitUntil { app.services.sessions.sessions.map(\.url.lastPathComponent) == ["Porto.md"] }
        #expect(lisbon.session.phase == .closed)
        await browser.deactivate()
        #expect(app.services.sessions.sessions.isEmpty)
    }

    @Test
    func aNoteOpenedRightAfterItsCloseStaysOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md"])
        let browser = await browse(app)
        let first = try #require(browser.open("Lisbon.md"))
        try await waitUntil { first.reading != nil }

        browser.close(first)
        let again = try #require(browser.open("Lisbon.md"))

        try await waitUntil { again.reading != nil }
        #expect(again.session.phase == .ready)
        #expect(app.services.sessions.sessions.count == 1)
        await browser.deactivate()
    }

    @Test
    func aNoteTrashedElsewhereClosesAndAnotherStaysOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Trips/Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        _ = browser.open("Trips/Lisbon.md")

        await browser.closeOpenFile(trashing: "Porto.md")
        #expect(browser.openFile == "Trips/Lisbon.md")
        let lisbon = try #require(browser.note)
        await browser.closeOpenFile(trashing: "Trips")

        #expect(browser.note == nil)
        #expect(lisbon.isGone)
        #expect(app.services.sessions.sessions.isEmpty)
        #expect(!browser.reopen(lisbon))
        await browser.deactivate()
    }

    @Test
    func aNoteFollowsItsFileAcrossARename() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Trips/Lisbon.md"])
        let browser = await browse(app)
        let note = try #require(browser.open("Trips/Lisbon.md"))
        try await waitUntil { note.reading != nil }

        _ = try app.services.files.rename(root.appendingPathComponent("Trips"), to: "Travel")

        try await waitUntil { note.path == "Travel/Lisbon.md" }
        #expect(browser.openFile == "Travel/Lisbon.md")
        await browser.deactivate()
    }

    @Test
    func aNoteShownAgainReopensWhereItMovedKeepingWhatItRead() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Trips/Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        let lisbon = try #require(browser.open("Trips/Lisbon.md"))
        try await waitUntil { lisbon.reading != nil }
        _ = try app.services.files.rename(root.appendingPathComponent("Trips"), to: "Travel")
        try await waitUntil { lisbon.path == "Travel/Lisbon.md" }
        _ = browser.open("Porto.md")

        #expect(browser.reopen(lisbon))

        #expect(browser.note === lisbon)
        #expect(lisbon.reading != nil)
        #expect(app.services.workspaceState.state(for: .internal(.notes)).recentFiles.first == "Travel/Lisbon.md")
        try await waitUntil { lisbon.session.phase == .ready }
        #expect(app.services.sessions.sessions.map { WorkspacePaths.relativePath(of: $0.url, in: root) } == ["Travel/Lisbon.md"])
        await browser.deactivate()
    }

    @Test
    func aRelockClearsALockedNoteLeftUnderAnother() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md", "Porto.md"])
        let service = app.services.notes
        try await service.setPassword("one", hint: nil)
        try await service.lock(root.appendingPathComponent("Lisbon.md"), in: root)
        let browser = await browse(app)
        let lisbon = try #require(browser.open("Lisbon.md"))
        try await waitUntil { lisbon.reading != nil }
        _ = browser.open("Porto.md")
        #expect(lisbon.reading != nil)

        await service.relock()

        try await waitUntil { lisbon.reading == nil }
        #expect(lisbon.session.document == nil && lisbon.session.key == nil)
        #expect(browser.reopen(lisbon))
        try await waitUntil { lisbon.isLocked }
        #expect(lisbon.reading == nil)
        #expect(try await service.unlock("one") == .opened)
        try await waitUntil { lisbon.reading != nil }
        await browser.deactivate()
    }

    @Test
    func aNoteReopenedAfterItsScreenLetGoIsLetGoAgainWithIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        let lisbon = try #require(browser.open("Lisbon.md"))
        browser.close(lisbon)
        _ = browser.open("Porto.md")

        #expect(browser.reopen(lisbon))
        browser.close(lisbon)

        #expect(browser.note == nil)
        try await waitUntil { app.services.sessions.sessions.isEmpty }
        await browser.deactivate()
    }

    @Test
    func aBrowserNoLongerShownOpensNoNotes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        let lisbon = try #require(browser.open("Lisbon.md"))

        await browser.deactivate()

        #expect(!browser.reopen(lisbon))
        #expect(browser.open("Porto.md") == nil)
        try await waitUntil { app.services.sessions.sessions.isEmpty }
    }

    @Test
    func aNoteMovedOutOfTheWorkspaceIsGone() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        let outside = root.deletingLastPathComponent().appendingPathComponent("Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        _ = try app.services.files.move(root.appendingPathComponent("Lisbon.md"), into: outside)

        try await waitUntil { note.isGone }
        #expect(browser.note == nil)
        #expect(!browser.reopen(note))
        await browser.deactivate()
    }

    @Test
    func aNoteTwoScreensShowStaysOpenUntilBothLetGo() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md"])
        let browser = await browse(app)
        let first = try #require(browser.open("Lisbon.md"))

        let second = browser.open("Lisbon.md")
        browser.close(first)

        #expect(second === first)
        #expect(browser.note === first)
        #expect(browser.reopen(first))
        browser.close(first)
        #expect(browser.note === first)
        browser.close(first)
        #expect(browser.note == nil)
        await browser.deactivate()
    }

    @Test
    func linksGoToOtherNotesInTheWorkspaceAndTheWeb() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Trips/Lisbon.md", "Trips/Kyoto Trip.md", "Groceries.md"])
        let browser = await browse(app)
        let note = try #require(browser.open("Trips/Lisbon.md"))
        let web = try #require(URL(string: "https://example.com/a"))

        #expect(browser.link("Kyoto%20Trip.md#days", in: note) == .note("Trips/Kyoto Trip.md"))
        #expect(browser.link("../Groceries.md", in: note) == .note("Groceries.md"))
        #expect(browser.link("https://example.com/a", in: note) == .web(web))
        for nowhere in ["#days", "Lisbon.md#days", "../../Outside.md", "photo.png", "ftp://example.com/a"] {
            #expect(browser.link(nowhere, in: note) == nil, "\(nowhere)")
        }
        await browser.deactivate()
    }

    @Test
    func remoteImagesStayAllowedForTheNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        #expect(!note.allowsRemoteImages)

        browser.allowRemoteImages(in: note)

        #expect(note.allowsRemoteImages)
        #expect(browser.open("Porto.md")?.allowsRemoteImages == false)
        #expect(browser.open("Lisbon.md")?.allowsRemoteImages == true)
        await browser.deactivate()
    }

    @Test
    func aNoteDecodesItsOwnImagesSmallAndBlocksWebOnes() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let markdown = ["![Tram](tram.png)", "![Web](https://example.com/a.png)", "![Later](later.png)", "![Text](list.txt)", "![Folder](folder.png)"]
        let root = try notes(in: app, ["Lisbon.md": markdown.joined(separator: "\n\n") + "\n", "list.txt": "Not an image\n"])
        try png(width: 800, height: 400).write(to: root.appendingPathComponent("tram.png"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("folder.png"), withIntermediateDirectories: false)
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        let images = note.reading?.blocks.compactMap { block -> ReadingImage? in
            guard case .image(let image) = block.content else {
                return nil
            }
            return image
        } ?? []
        try #require(images.count == 5)

        guard case .loaded(let tram, _, _) = await note.load(images[0], width: 200) else {
            Issue.record("The local image didn't load")
            return
        }
        #expect((tram.width, tram.height) == (200, 100))
        #expect(note.hasRemoteImages)
        guard case .blocked = await note.load(images[1], width: 200),
              case .unavailable = await note.load(images[2], width: 200),
              case .unreadable = await note.load(images[3], width: 200),
              case .unreadable = await note.load(images[4], width: 200) else {
            Issue.record("A web image loaded unallowed, or a missing file, a text file, or a folder loaded as an image would")
            return
        }
        await browser.deactivate()
    }

    @Test
    func onlyAnImageCarryingStrokesLoadsAsASketch() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "![Tram](tram.png)\n\n![Sketch](sketch.png)\n"])
        let plain = try png(width: 400, height: 200)
        try plain.write(to: root.appendingPathComponent("tram.png"))
        let payload = SketchChunk.Payload(canvasSize: CGSize(width: 200, height: 100), drawing: Data([1, 2, 3]))
        try #require(SketchChunk.embedding(payload, in: plain)).write(to: root.appendingPathComponent("sketch.png"))
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        let images = note.reading?.blocks.compactMap { block -> ReadingImage? in
            guard case .image(let image) = block.content else {
                return nil
            }
            return image
        } ?? []
        try #require(images.count == 2)

        guard case .loaded(_, let tram, _) = await note.load(images[0], width: 200),
              case .loaded(_, let sketch, _) = await note.load(images[1], width: 200) else {
            Issue.record("The images didn't load")
            return
        }
        #expect(!tram)
        #expect(sketch)
        await browser.deactivate()
    }

    @Test
    func aLockedImageLoadsOnlyWithItsKey() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "![Tram](tram.png)\n"])
        let key = try await NoteKey.derive(from: "password", parameters: .random())
        try LockedImageEnvelope.seal(png(width: 400, height: 200), with: key).write(to: root.appendingPathComponent("tram.png"))
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        guard case .image(let image)? = note.reading?.blocks.first?.content else {
            Issue.record("The note doesn't show its image")
            return
        }
        guard case .unreadable = await note.load(image, width: 200) else {
            Issue.record("It loaded without its key")
            return
        }

        let keys = NoteKeyring()
        keys.add(key)
        let unlocked = NoteEditor(path: "Lisbon.md", session: note.session, allowsRemoteImages: false, keys: keys)
        guard case .loaded(let tram, _, isLocked: true) = await unlocked.load(image, width: 200) else {
            Issue.record("It didn't load with its key")
            return
        }
        #expect((tram.width, tram.height) == (200, 100))
        await browser.deactivate()
    }

    @Test
    func aTallImageFillsTheWidthUpToFourWidthsHigh() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "![Screenshot](shot.png)\n\n![Strip](strip.png)\n"])
        try png(width: 400, height: 1_200).write(to: root.appendingPathComponent("shot.png"))
        try png(width: 100, height: 2_000).write(to: root.appendingPathComponent("strip.png"))
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        let images = note.reading?.blocks.compactMap { block -> ReadingImage? in
            guard case .image(let image) = block.content else {
                return nil
            }
            return image
        } ?? []
        try #require(images.count == 2)

        guard case .loaded(let shot, _, _) = await note.load(images[0], width: 200),
              case .loaded(let strip, _, _) = await note.load(images[1], width: 200) else {
            Issue.record("The images didn't load")
            return
        }
        #expect((shot.width, shot.height) == (200, 600))
        #expect((strip.width, strip.height) == (40, 800))
        await browser.deactivate()
    }

    @Test
    func aNoteShownAgainTakesWebImagesAllowedOnAnotherScreenOfIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md", "Porto.md"])
        let browser = await browse(app)
        let first = try #require(browser.open("Lisbon.md"))
        let porto = try #require(browser.open("Porto.md"))
        let second = try #require(browser.open("Lisbon.md"))
        try #require(second !== first)
        browser.allowRemoteImages(in: second)
        browser.close(second)
        #expect(browser.reopen(porto))
        browser.close(porto)

        #expect(browser.reopen(first))
        #expect(first.allowsRemoteImages)
        await browser.deactivate()
    }

    @Test
    func webImagesLoadOnceAllowedAndOnlyAnUnreachableOneMayLoadLater() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let host = TestImageHost(serving: try png(width: 400, height: 400))
        defer { host.remove() }
        try notes(in: app, ["Lisbon.md": "![Tram](\(host.url("tram.png").absoluteString))\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil }
        guard case .image(let image) = note.reading?.blocks.first?.content else {
            Issue.record("The note's image wasn't read")
            return
        }
        browser.allowRemoteImages(in: note)

        guard case .loaded = await note.load(image, width: 100) else {
            Issue.record("The allowed web image didn't load")
            return
        }
        host.isOffline = true
        guard case .unavailable = await note.load(image, width: 100) else {
            Issue.record("An unreachable web image wasn't left to load later")
            return
        }
        host.isOffline = false
        host.status = 404
        guard case .unreadable = await note.load(image, width: 100) else {
            Issue.record("A refused web image was left to load later")
            return
        }
        await browser.deactivate()
    }

    private func png(width: Int, height: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test
    func aNoteRestoredOnceItsWorkspaceIsRenamedGoesBackInIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let old = try notes(in: app, ["Trips/A.md"])
        let browser = await browse(app)
        let note = try #require(browser.open("Trips/A.md"))
        try await waitUntil { note.session.phase == .ready }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let trash = try folder.folder(".Trash").appendingPathComponent("Trips")
        try await Task.detached { try CoordinatedFiles.move(old.appendingPathComponent("Trips"), to: trash) }.value
        try await waitUntil { note.session.isDeleted }

        try app.services.workspaces.rename(.notes, to: "Renamed")
        browser.rootMoved()
        await note.session.recreate()

        let now = try #require(app.services.workspaces.directory(for: .notes))
        #expect(FileManager.default.fileExists(atPath: now.appendingPathComponent("Trips/A.md").path))
        #expect(!FileManager.default.fileExists(atPath: old.path))
        await browser.deactivate()
    }
}
