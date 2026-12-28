import Foundation
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

extension WorkspaceWindowModelTests {
    @Test
    func aFolderWorkspacesNoteIsSavedAndOffersWhyItCantBeSharedWithPeople() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try Data("# Trip\n".utf8).write(to: folder.url.appendingPathComponent("Trip.md"))
        let window = await app.window(.folder(at: folder.url))
        await window.open("Trip.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded && document.session?.phase == .ready }
        document.editor.load("# Trip\n\nTyped.\n")
        document.editor.onTextChange?()

        await window.shareOpenFile()

        #expect(try contents(of: folder.url.appendingPathComponent("Trip.md")) == "# Trip\n\nTyped.\n")
        let picker = try #require(app.system.sharingPickers.first)
        let reason = "Only notes in iCloud workspaces can be shared with people. Move this note into one to share it."
        #expect(picker.extras == [.unavailable(reason), .exportPDF, .exportHTML])
        let item = try await picker.item.loadItem(forTypeIdentifier: "public.file-url")
        let shared = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        #expect(shared?.standardizedFileURL == folder.url.appendingPathComponent("Trip.md").standardizedFileURL)

        picker.chose(.unavailable(reason))
        #expect(window.error?.title == "Can't Share with People")
        #expect(window.error?.message == reason)
        await window.deactivate()
    }

    @Test
    func theShareSheetsExportsExportTheOpenNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Trip\n".utf8).write(to: notes.appendingPathComponent("Trip.md"))
        let window = await app.window(.internal(.notes), sourceMode: false)
        await window.open("Trip.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }

        await window.shareOpenFile()
        let picker = try #require(app.system.sharingPickers.first)
        let pdf = folder.url.appendingPathComponent("Trip.pdf")
        app.system.exportDestination = pdf
        picker.chose(.exportPDF)

        // Printing, observed, ends after the PDF is written.
        try await waitUntil { !window.isPrinting && FileManager.default.fileExists(atPath: pdf.path) }
        #expect(window.error == nil)
        await window.deactivate()
    }

    @Test
    func aNoteIsSharedWithTheNotesWhoseEditsWontSave() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        await window.open("Welcome.md")
        let document = try #require(window.document)
        try await waitUntil { document.isTextLoaded }
        document.editor.load("# Typed\n")
        document.editor.onTextChange?()

        var held = await window.sharingDocuments()
        #expect(try contents(of: try #require(window.openFileURL)) == "# Typed\n")
        #expect(held.unsavedNotes.isEmpty)
        #expect(held.rewrites === app.services.sessions.rewrites)

        let session = try #require(document.session)
        session.edit { $0 = MarkdownParser.parse(SourceBuffer("# Typed more\n")) }
        try coordinatedWrite("# Theirs\n", to: session.url)
        try await waitUntil { session.hasConflict }
        held = await window.sharingDocuments()
        #expect(held.unsavedNotes == [session.url])
        await window.deactivate()
    }

    @Test
    func aNoteStillLoadingOffersNoExports() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = folder.url.appendingPathComponent("Trip.md")
        try Data("# Trip\n".utf8).write(to: note)
        let window = await app.window(.folder(at: folder.url))
        let hold = HeldReads(of: note)
        defer { hold.stop() }
        let opening = Task { await window.open("Trip.md") }
        try await waitUntil { hold.state.holding == 1 }
        #expect(window.openFile == "Trip.md")

        await window.shareOpenFile()

        #expect(app.system.sharingPickers.first?.extras.count == 1)
        hold.letGo()
        await opening.value
        await window.deactivate()
    }

    @Test
    func sharingANoteStillBeingLockedWarnsFirst() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("Text\n".utf8).write(to: notes.appendingPathComponent("Secret.md"))
        try await app.services.notes.setPassword("one", hint: nil)
        let window = await app.window(.internal(.notes))
        await window.open("Secret.md")
        let session = try #require(window.document?.session)
        try await waitUntil { session.phase == .ready }
        let (began, begin) = AsyncStream.makeStream(of: Void.self)
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let busy = Task { await app.services.notes.serially { begin.yield(); for await _ in gate {} } }
        for await _ in began { break }

        let locking = Task { await window.lockNote("Secret.md", readableImages: 0) }
        try await waitUntil { window.locking != nil }
        let sharing = Task { await window.shareOpenFile() }
        open.finish()
        await busy.value
        await locking.value
        await sharing.value

        #expect(window.confirmation == .shareLockedNote("Secret.md"))
        #expect(app.system.sharingPickers.isEmpty)
        await window.deactivate()
    }

    @Test
    func theFilesAShareLeavesOutAreNamed() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        await window.tellLeftOut(["map.png", "photo.jpg", "photo.jpg"], of: "Trips/Plan.md")

        #expect(app.system.windowNotices == ["Some Files Weren't Shared"])
        #expect(app.system.windowNoticeDetails.first?.contains("“Plan” with don't get “map.png”, “photo.jpg” (2 files).") == true)
        await window.deactivate()
    }

    @Test
    func nothingOpenSharesNothing() async {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))

        await window.shareOpenFile()

        #expect(app.system.sharingPickers.isEmpty)
        await window.deactivate()
    }

    @Test
    func aSharedNotesMarkFollowsItsMovesHereAtOnce() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let services = app.services
        services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: services.settings,
            registry: services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        let root = try #require(services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips/Archive"), withIntermediateDirectories: true)
        try Data("# Plan\n".utf8).write(to: root.appendingPathComponent("Trips/Plan.md"))
        try Data("# Plans\n".utf8).write(to: root.appendingPathComponent("Trips/Plans.md"))
        let window = await app.window(.internal(.notes))
        window.setExpanded(true, folder: "Trips")
        await window.load("Trips")
        let two = ShareAudience(people: 2, byLink: false)
        sync.sharedNotes = [.notes: ["Trips/Plan.md": two]]
        #expect(window.sharedAudience(for: try #require(window.node(at: "Trips/Plan.md"))) == two)
        #expect(window.sharedAudience(for: try #require(window.node(at: "Trips/Plans.md"))) == nil)

        try await window.rename("Trips/Plan.md", to: "Trip.md")
        #expect(sync.sharedNotes == [.notes: ["Trips/Trip.md": two]])
        await window.transfer("Trips/Trip.md", into: "Trips/Archive", copying: false)
        #expect(sync.sharedNotes == [.notes: ["Trips/Archive/Trip.md": two]])
        try await window.rename("Trips", to: "Travel")
        #expect(sync.sharedNotes == [.notes: ["Travel/Archive/Trip.md": two]])
        await window.deactivate()
    }

    @Test
    func trashingSharedNotesAsksOnlyWhetherToStopSharing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        let window = await app.window(.internal(.notes))
        sync.sharedNotes = [
            .notes: ["Trips/Plan.md": ShareAudience(people: 2, byLink: false), "Trips/Days/Day 1.md": ShareAudience(people: 0, byLink: true)]
        ]

        #expect(window.trashStopsSharing("Trips/Plan.md")?.message == "Stop sharing “Plan” with 2 people?")
        #expect(window.trashStopsSharing("Trips/Plan.md")?.detail == "Moving it to the Trash removes it for everyone it's shared with.")
        #expect(window.trashStopsSharing("Trips/Days")?.message == "Stop sharing a note in “Days”?")
        #expect(window.trashStopsSharing("Trips")?.message == "Stop sharing 2 notes in “Trips”?")
        #expect(window.trashStopsSharing("Trips/Days")?.detail.contains("its shared note for everyone it's shared with") == true)
        #expect(window.trashStopsSharing("Trips/Plans.md") == nil)
        #expect(window.trashStopsSharing("Trip") == nil)
        await window.deactivate()
    }

    @Test
    func aTrashThatAskedKeepsTheAnswerUntilItFailsOrIsUndoneAndRedoTakesItAgain() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync,
            settings: app.services.settings,
            registry: app.services.workspaces,
            system: app.system,
            profileExpiry: nil
        )
        let window = await app.window(.internal(.notes))
        let two = ShareAudience(people: 2, byLink: false)
        sync.sharedNotes = [.notes: ["Trips/Plan.md": two, "Trips/Gone.md": two]]
        let root = try #require(app.services.workspaces.directory(for: .notes))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Trips"), withIntermediateDirectories: true)
        try Data("# Plan\n".utf8).write(to: root.appendingPathComponent("Trips/Plan.md"))
        try Data("# Days\n".utf8).write(to: root.appendingPathComponent("Trips/Days.md"))
        let manager = undoable(window)
        await asOneEvent(manager) { await window.moveToTrash("Trips/Gone.md") }
        #expect(sync.trashAnswers.isEmpty, "A trash that fails takes back its answer")
        await asOneEvent(manager) { await window.moveToTrash("Trips/Plan.md") }
        #expect(sync.trashAnswers.values.map(\.path).sorted() == ["trips/plan.md"])
        #expect(manager.undoActionName == "Move to Trash")
        await settle(window) { manager.undo() }
        #expect(sync.trashAnswers.isEmpty)
        await settle(window) { manager.redo() }
        #expect(sync.trashAnswers.values.map(\.path).sorted() == ["trips/plan.md"], "Redo takes the answer the person gave")

        await asOneEvent(manager) { await window.moveToTrash("Trips/Days.md") }
        await settle(window) { manager.undo() }
        sync.sharedNotes[.notes]?["Trips/Days.md"] = two
        await settle(window) { manager.redo() }
        #expect(sync.trashAnswers.values.map(\.path).sorted() == ["trips/plan.md"], "A trash that didn't ask answers nothing")
        await window.deactivate()
    }

    @Test
    func theOpenNotesShareStatusFollowsItsShareAndEditsEitherWayShared() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = ICloudSyncModel(
            sync: sync, settings: app.services.settings, registry: app.services.workspaces, system: app.system, profileExpiry: nil, now: { now }
        )
        let root = try #require(app.services.workspaces.directory(for: .notes))
        for name in ["Mine", "Theirs", "Plain"] {
            try Data("# \(name)\n".utf8).write(to: root.appendingPathComponent(name + ".md"))
        }
        let share = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "share")
        sync.sharedNotes = [.notes: ["Mine.md": ShareAudience(people: 2, byLink: false)]]
        let theirs = ReceivedNote(ownerName: "Ann", isReadOnly: true, canInvite: false, isDetached: false, share: share)
        sync.receivedNotes = [.notes: ["Theirs.md": theirs]]
        let window = await app.window(.internal(.notes))

        await window.open("Mine.md")
        #expect(window.openNoteShareStatus()?.line == "Shared with 2 people")
        sync.sharedNoteEdits = [.notes: ["Mine.md": [ShareEdit(name: nil, isCurrentUser: true, date: now - 60)]]]
        #expect(window.openNoteShareStatus()?.line == "Shared with 2 people · You edited 1 min ago")

        await window.open("Theirs.md")
        #expect(window.openNoteShareStatus()?.line == "Shared by Ann · view only")
        sync.receivedNoteEdits = [.notes: ["theirs.md": [ShareEdit(name: "Ann", isCurrentUser: false, date: now)]]]
        #expect(window.openNoteShareStatus()?.line == "Shared by Ann · view only · Ann edited just now")

        await window.open("Plain.md")
        #expect(window.openNoteShareStatus() == nil)
        await window.deactivate()
    }
}
