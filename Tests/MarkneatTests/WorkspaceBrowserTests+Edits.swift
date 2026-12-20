@testable import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
import Observation
import Testing

extension WorkspaceBrowserTests {
    @Test
    func aTaskTicksAndClearsFromItsBox() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "- [ ] Tickets\n- [x] Hotel\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.toggleTask(in: try block(in: note, opening: .task(checked: false)), at: 0))
        try await waitUntil { note.canEdit }
        #expect(note.toggleTask(in: try block(in: note, opening: .task(checked: true), last: true), at: 0))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "- [x] Tickets\n- [ ] Hotel\n")
        await browser.deactivate()
    }

    @Test
    func aNestedTaskTicksAtItsOwnDepth() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "- [ ] Trip\n  - [ ] Tickets\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.toggleTask(in: try #require(note.reading?.blocks.last), at: 1))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "- [ ] Trip\n  - [x] Tickets\n")
        await browser.deactivate()
    }

    @Test
    func anEditMadeBeforeTheNoteReadsAgainIsRefused() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "- [ ] Tickets\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }
        let tickets = try block(in: note, opening: .task(checked: false))

        #expect(note.toggleTask(in: tickets, at: 0))
        #expect(!note.toggleTask(in: tickets, at: 0))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "- [x] Tickets\n")
        await browser.deactivate()
    }

    @Test
    func aParagraphOrHeadingIsEditedAsItsMarkdown() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "## 2. Lisbon\n\nTrams **all** day.\n\n```\ncode\n```\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }
        let blocks = try #require(note.reading?.blocks)

        #expect(note.markdown(of: blocks[0]) == "2. Lisbon")
        #expect(note.markdown(of: blocks[1]) == "Trams **all** day.")
        #expect(note.markdown(of: blocks[2]) == nil)
        #expect(note.replace(blocks[1], from: "Trams **all** day.", withMarkdown: "Trams _all_ night.\n\n\nAnd day.\n"))
        try await waitUntil { note.canEdit }
        #expect(note.replace(try #require(note.reading?.blocks[0]), from: "2. Lisbon", withMarkdown: "3. Porto"))
        await note.session.save()

        let text = try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8)
        #expect(text == "## 3. Porto\n\nTrams _all_ night.\nAnd day.\n\n```\ncode\n```\n")
        await browser.deactivate()
    }

    @Test
    func aBlockSavedUnchangedIsNoEdit() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "Lisbon\n===\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }
        let heading = try #require(note.reading?.blocks.first)

        #expect(note.replace(heading, from: "Lisbon", withMarkdown: "Lisbon\n"))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "Lisbon\n===\n")
        #expect(note.canEdit)
        await browser.deactivate()
    }

    @Test
    func aParagraphEmptiedBetweenTwoListsJoinsThemWithoutReadingTheFileAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "1. Tickets\n\nThen:\n\n1. Hotel\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.replace(try #require(note.reading?.blocks[1]), from: "Then:", withMarkdown: ""))
        await note.session.save()

        let text = try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8)
        #expect(text == "1. Tickets\n\n\n\n2. Hotel\n")
        #expect(note.session.rereadGeneration == nil)
        await browser.deactivate()
    }

    @Test
    func aSheetsEditLandsOnItsParagraphOnceTheBlocksMoveAndNowhereIfItChanged() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "Trams.\n\nTiles.\n"])
        let url = root.appendingPathComponent("Lisbon.md")
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }
        let tiles = try #require(note.reading?.blocks.last)

        try coordinatedWrite("Ferries.\n\nTrams.\n\nTiles.\n", to: url)
        try await waitUntil { note.reading?.blocks.count == 3 && note.canEdit }
        #expect(note.replace(tiles, from: "Tiles.", withMarkdown: "Blue tiles."))
        await note.session.save()
        #expect(try String(contentsOf: url, encoding: .utf8) == "Ferries.\n\nTrams.\n\nBlue tiles.\n")

        try coordinatedWrite("Ferries.\n\nTrams.\n\nGreen tiles.\n", to: url)
        try await waitUntil { note.reading.flatMap { note.markdown(of: $0.blocks[2]) } == "Green tiles." }
        #expect(!note.replace(tiles, from: "Blue tiles.", withMarkdown: "Red tiles."))
        await browser.deactivate()
    }

    @Test
    func aNoteShownAgainTakesNoEditUntilItsNewSessionReads() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        try notes(in: app, ["Lisbon.md": "- [ ] Tickets\n", "Porto.md": "Porto\n"])
        let browser = await browse(app)
        let lisbon = try #require(browser.open("Lisbon.md"))
        try await waitUntil { lisbon.reading != nil && lisbon.canEdit }
        _ = try #require(browser.open("Porto.md"))
        try await waitUntil { app.services.sessions.sessions.map(\.url.lastPathComponent) == ["Porto.md"] }

        #expect(browser.reopen(lisbon))
        let turning = EditableTurn(lisbon)
        try await waitUntil { lisbon.canEdit }

        #expect(turning.seen?.sessionTakesEdits == true)
        #expect(turning.seen?.canEdit == false)
        await browser.deactivate()
    }

    @Test(arguments: [
        ("1. One\n", NoteEditor.Addition.paragraph, "1. One\n\nTwo\n"),
        ("1. One\n", .listItem, "1. One\n2. Two\n"),
        ("1. One\n", .task, "1. One\n2. [ ] Two\n"),
        ("1) One\n", .listItem, "1) One\n2) Two\n"),
        ("* One\n", .listItem, "* One\n* Two\n"),
        ("- [x] One\n", .listItem, "- [x] One\n- Two\n")
    ])
    func textAddedAtTheEndJoinsTheListBeforeItUnlessAParagraph(list: String, addition: NoteEditor.Addition, written: String) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "Intro\n\n" + list])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.append("  Two\n\n", as: addition))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "Intro\n\n" + written)
        #expect(note.session.rereadGeneration == nil)
        await browser.deactivate()
    }

    @Test
    func anItemAddedAfterAParagraphStartsABulletedList() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "Intro\n"])
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.append("Tickets", as: .listItem))
        await note.session.save()

        #expect(try String(contentsOf: root.appendingPathComponent("Lisbon.md"), encoding: .utf8) == "Intro\n\n- Tickets\n")
        #expect(note.session.rereadGeneration == nil)
        await browser.deactivate()
    }

    @Test(arguments: [true, false])
    func aConflictTakesNoEditsUntilOneVersionIsKept(keepingMine: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let root = try notes(in: app, ["Lisbon.md": "- [ ] Tickets\n"])
        let url = root.appendingPathComponent("Lisbon.md")
        let browser = await browse(app)
        let note = try #require(browser.open("Lisbon.md"))
        try await waitUntil { note.reading != nil && note.canEdit }

        #expect(note.toggleTask(in: try block(in: note, opening: .task(checked: false)), at: 0))
        try coordinatedWrite("- [ ] Tickets\n- [ ] Hotel\n", to: url)
        try await waitUntil { note.hasConflict }
        #expect(!note.isEditable)
        #expect(!note.append("Ferry", as: .listItem))
        if keepingMine {
            await note.keepMine()
        } else {
            await note.useTheirs()
        }
        try await waitUntil { note.isEditable && note.canEdit }

        #expect(!note.hasConflict)
        #expect(note.append("Ferry", as: .listItem))
        await note.session.save()
        let kept = keepingMine ? "- [x] Tickets\n" : "- [ ] Tickets\n- [ ] Hotel\n"
        #expect(try String(contentsOf: url, encoding: .utf8) == kept + "- Ferry\n")
        await browser.deactivate()
    }

    @Test
    func aNoteSharedToViewOnlyTakesNoEditsUntilItsShareLetsItChange() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let (sync, _) = try await placeSharedNote(in: app)
        try setSharedNoteReadOnly(true, in: sync)
        let browser = await browse(app)
        let note = try #require(browser.open("Trips/Plan.md"))
        try await waitUntil { note.reading != nil && note.shareLock != nil }

        #expect(note.shareLock == .viewOnly(owner: "Ann"))
        #expect(!note.isEditable)
        #expect(!note.append("Mine", as: .paragraph))
        try setSharedNoteReadOnly(false, in: sync)
        try await waitUntil { note.isEditable }
        #expect(note.shareLock == nil)
        #expect(note.append("Mine", as: .paragraph))
        await browser.deactivate()
    }

    /// The block whose containers open with `marker`, the first or last.
    private func block(in note: NoteEditor, opening marker: ReadingMarker, last: Bool = false) throws -> ReadingBlock {
        let blocks = try #require(note.reading?.blocks).filter { $0.containers.first == .item(marker) }
        return try #require(last ? blocks.last : blocks.first)
    }
}

/// What a note says the moment it turns editable, before it reads its session's blocks.
@MainActor
private final class EditableTurn {
    private(set) var seen: (sessionTakesEdits: Bool, canEdit: Bool)?

    init(_ note: NoteEditor) {
        withObservationTracking { _ = note.isEditable } onChange: { [weak self, weak note] in
            MainActor.assumeIsolated {
                if let note {
                    self?.seen = (note.session.isEditable, note.canEdit)
                }
            }
        }
    }
}
