import Foundation
@testable import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

extension WorkspaceBrowserTests {
    @Test
    func aNewLockedNoteIsSealedFromTheStartUnderTheNameTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md"])
        let browser = await browse(app)
        guard case .failed = await browser.newNote("# Secret", in: "", isLocked: true) else {
            Issue.record("A note was locked with no password")
            return
        }
        try await app.services.notes.setPassword("one", hint: nil)
        let key = try #require(app.services.notes.key)

        #expect(await browser.newNote("# Secret", in: "", isLocked: true) == .done("Untitled.md"))
        #expect(await browser.newNote("# Secret", in: "", named: "Plans", isLocked: true) == .done("Plans.md"))
        guard case .failed(let error) = await browser.newNote("Other", in: "", named: "plans", isLocked: true) else {
            Issue.record("A taken name was made")
            return
        }
        #expect(error.message == "Something with that name is already there.")
        for name in ["Untitled.md", "Plans.md"] {
            let data = try Data(contentsOf: root.appendingPathComponent(name))
            #expect(try LockedNoteEnvelope.open(data, with: key) == Data("# Secret\n".utf8))
            let node = try #require(browser.items(in: "").first { $0.name == name })
            #expect(browser.summary(for: node)?.isLocked == true)
        }
        await browser.deactivate()
    }

    @Test
    func lockingANoteSaysWhatStaysReadableAndRemovingItsLockPutsItBack() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Kyoto.md": "![](a.png) ![](b.png)\n", "Lisbon.md": "![](b.png)\n"])
        for name in ["a.png", "b.png"] {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        let browser = await browse(app)
        try await app.services.notes.setPassword("one", hint: nil)

        #expect(try await browser.lockQuestion("Kyoto.md").detail.contains("One of its images stays readable"))
        #expect(await browser.lock("Kyoto.md", readableImages: 1) == .done("Kyoto.md"))
        #expect(LockedImageEnvelope.isLocked(root.appendingPathComponent("a.png")))
        #expect(!LockedImageEnvelope.isLocked(root.appendingPathComponent("b.png")))
        #expect(await !browser.isShut("Kyoto.md"))

        await app.services.notes.relock()
        #expect(await browser.isShut("Kyoto.md"))
        #expect(await browser.leavesImages(trashing: "Kyoto.md"))
        #expect(await !browser.leavesImages(trashing: "Lisbon.md"))
        guard case .failed = await browser.removeLock("Kyoto.md") else {
            Issue.record("A shut note's lock was removed")
            return
        }
        #expect(browser.notesUnlock(for: "Kyoto.md").prompt == "Enter your notes password to open it.")
        #expect(try await app.services.notes.unlock("one") == .opened)
        #expect(await browser.removeLock("Kyoto.md") == .done("Kyoto.md"))
        #expect(try String(contentsOf: root.appendingPathComponent("Kyoto.md"), encoding: .utf8) == "![](a.png) ![](b.png)\n")
        #expect(try Data(contentsOf: root.appendingPathComponent("a.png")) == Data("a.png".utf8))
        await browser.deactivate()
    }

    /// The image is locked in Finder, so it can't be sealed.
    @Test
    func anImageThatCouldntBeLockedIsNamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Kyoto.md": "![](a.png)\n"])
        let image = root.appendingPathComponent("a.png")
        try Data("a".utf8).write(to: image)
        #expect(chflags(image.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(image.path, 0) }
        let browser = await browse(app)
        try await app.services.notes.setPassword("one", hint: nil)
        let question = try await browser.lockQuestion("Kyoto.md")
        #expect(question.readableImages == 0)

        guard case .done("Kyoto.md", let warning) = await browser.lock("Kyoto.md", readableImages: question.readableImages) else {
            Issue.record("The note wasn't locked")
            return
        }
        #expect(warning?.message.contains("“a.png”") == true)
        await browser.deactivate()
    }

    @Test
    func aNoteLockedElsewhereLosesItsMatchesThoughNotOpen() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Kyoto.md": "Temples\n"])
        let browser = await browse(app)
        try await app.services.notes.setPassword("one", hint: nil)
        app.services.notes.setTimeout(.never)
        let key = try #require(app.services.notes.key)
        browser.searchQuery = "temples"
        await app.clock.waitForSleepers(1)
        app.clock.advance(by: WorkspaceBrowser.searchDelay)
        try await waitUntil { browser.searchResults.map(\.path) == ["Kyoto.md"] && !browser.isSearching }

        let root = try #require(browser.root)
        try await FileWork.onQueue { try MarkdownFileStore.lock(root.appendingPathComponent("Kyoto.md"), with: key) }
        browser.filesChanged([WorkspaceFileEvent(path: FileTreeLister.realPath(of: root) + "/Kyoto.md", flags: .modified)])
        try await waitUntil { browser.searchResults.isEmpty }
        await browser.deactivate()
    }

    /// `renamed`: on another device, while it's open here.
    @Test(arguments: [false, true])
    func aNoteLockedWhileSearchedLosesItsMatches(renamed: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Kyoto.md": "Temples\n"])
        let browser = await browse(app)
        try await app.services.notes.setPassword("one", hint: nil)
        browser.searchQuery = "temples"
        // The idle timer sleeps too.
        await app.clock.waitForSleepers(2)
        app.clock.advance(by: WorkspaceBrowser.searchDelay)
        try await waitUntil { browser.searchResults.map(\.path) == ["Kyoto.md"] && !browser.isSearching }

        var path = "Kyoto.md"
        if renamed {
            let note = try #require(browser.open(path))
            try await waitUntil { note.canEdit }
            let root = try #require(browser.root)
            path = "Trip.md"
            try CoordinatedFiles.move(root.appendingPathComponent("Kyoto.md"), to: root.appendingPathComponent(path))
            try await waitUntil { note.path == path }
        }
        #expect(await browser.lock(path, readableImages: 0) == .done(path))
        try await waitUntil { browser.searchResults.isEmpty }
        if renamed {
            // It searches again, for one that's only renamed.
            try await waitUntil { browser.isSearching }
            await app.clock.waitForSleepers(2)
            app.clock.advance(by: WorkspaceBrowser.searchDelay)
        }
        try await waitUntil { !browser.isSearching }
        #expect(browser.searchResults.isEmpty)
        await browser.deactivate()
    }

    @Test
    func editingOrScrollingANotePutsOffTheRelock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Kyoto.md": "Temples\n"])
        let service = app.services.notes
        let browser = await browse(app)
        try await service.setPassword("one", hint: nil)
        #expect(await browser.lock("Kyoto.md", readableImages: 0) == .done("Kyoto.md"))
        let note = try #require(browser.open("Kyoto.md"))
        try await waitUntil { note.canEdit && note.isProtected }

        app.clock.advance(by: .seconds(100))
        #expect(note.append("Gardens", as: .paragraph))
        #expect(service.lastActivity == .seconds(100))
        app.clock.advance(by: .seconds(100))
        note.used()
        #expect(service.lastActivity == .seconds(200))
        await browser.deactivate()
    }

    /// The images locked in Finder and read-only, not one another note shows, which the question told of, or the one sealed.
    @Test
    func aWindowNamesTheImagesItCouldntLock() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Kyoto.md": "![](a.png) ![](ro.png) ![](ok.png) ![](b.png)\n", "Lisbon.md": "![](b.png)\n"])
        let images = ["a.png", "ro.png", "ok.png", "b.png"].map { root.appendingPathComponent($0) }
        try images.forEach { try Data("a".utf8).write(to: $0) }
        #expect(chflags(images[0].path, UInt32(UF_IMMUTABLE)) == 0 && chmod(images[1].path, 0o444) == 0)
        defer { chflags(images[0].path, 0) }
        let window = await app.window(.internal(.notes))
        try await app.services.notes.setPassword("one", hint: nil)

        await window.lockNote("Kyoto.md", readableImages: 1)
        let message = try #require(window.error).message
        #expect(message.contains("“a.png”") && message.contains("“ro.png”") && !message.contains("“ok.png”"))
        await window.deactivate()
    }
}
