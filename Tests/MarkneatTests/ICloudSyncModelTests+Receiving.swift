import Foundation
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// Opening a share link: where the note goes, and what the person hears when it can't come yet.
extension ICloudSyncModelTests {
    static let sharedRoot = SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "file-plan")

    func invitation(
        _ root: SyncRecordID = sharedRoot, owner isOwner: Bool = false, accepted: @escaping @MainActor () async -> Void = {}
    ) -> ShareInvitation {
        ShareInvitation(note: SharedNoteLink(root: root, title: "Plan", isOwner: isOwner), accept: accepted)
    }

    @Test
    func aSharedNoteAsksWhereItGoesTurningSyncOnWhenOff() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.settings.update { $0.syncsWorkspaces = false }
        try app.services.workspaces.create(named: "Work")
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        app.system.choosesWorkspace = "Work"
        var accepts = 0

        let url = await model.receive(invitation { accepts += 1 }, suggesting: nil, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions == [
            FakeSystem.WorkspaceQuestion(title: "Plan", offered: ["Notes", "Work"], suggested: .notes, turningOnSync: true)
        ])
        #expect(model.syncsWorkspaces)
        #expect(sync.isStarted)
        #expect(accepts == 1)
        // The stub's iCloud holds no shares, so nothing arrives.
        #expect(url == nil)
        #expect(app.system.notices == ["“Plan” isn't on this device yet. It appears in “Work” once iCloud sync brings it."])
        #expect(app.system.waits.isEmpty)
        sync.stop()
    }

    @Test
    func aSlowAcceptShowsAWaitWhoseCancelOpensNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        app.system.choosesWorkspace = "Notes"
        var accepting: CheckedContinuation<Void, Never>?
        let shown = app.clock.now.advanced(by: WorkspaceWindowModel.printProgressDelay)

        let receiving = Task {
            await model.receive(invitation { await withCheckedContinuation { accepting = $0 } }, suggesting: nil, in: nil, system: app.system)
        }
        await app.clock.waitForSleep(until: shown)
        let wait = await withCheckedContinuation { shownWait in
            app.system.showsWait = { shownWait.resume(returning: $0) }
            app.clock.advance(by: WorkspaceWindowModel.printProgressDelay)
        }
        #expect(wait.message == "Opening “Plan”…")
        wait.cancel()
        #expect(wait.hasEnded)
        // Accepting began before the wait's delay did.
        try #require(accepting).resume()

        #expect(await receiving.value == nil)
        #expect(app.system.notices.isEmpty)
        #expect(app.system.waits.count == 1)
        sync.stop()
    }

    @Test
    func aSharedNoteOffersOnlyTheWorkspacesSyncPlacesNotesIn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let trips = try app.services.workspaces.create(named: "Trips")
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.setSyncsWorkspaces(true)
        try await waitUntil { sync.isStarted && sync.status != .syncing && !sync.sharedNoteWorkspaces.isEmpty }
        sync.store?.update { $0.detached.insert(trips.id) }

        _ = await model.receive(invitation(), suggesting: work.id, in: nil, system: app.system)
        _ = await model.receive(invitation(), suggesting: trips.id, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions == [
            FakeSystem.WorkspaceQuestion(title: "Plan", offered: ["Notes", "Work"], suggested: work.id, turningOnSync: false),
            FakeSystem.WorkspaceQuestion(title: "Plan", offered: ["Notes", "Work"], suggested: .notes, turningOnSync: false)
        ])
        sync.stop()
    }

    @Test
    func cancellingAcceptsNothingAndLeavesSyncOff() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        app.services.settings.update { $0.syncsWorkspaces = false }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        var accepts = 0

        let url = await model.receive(invitation { accepts += 1 }, suggesting: nil, in: nil, system: app.system)

        #expect(url == nil)
        #expect(accepts == 0)
        #expect(!model.syncsWorkspaces)
        #expect(app.system.notices.isEmpty)
    }

    @Test
    func theOwnersOwnLinkAsksNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)

        _ = await model.receive(invitation(owner: true), suggesting: nil, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions.isEmpty)
        #expect(app.system.notices == ["“Plan” isn't on this device yet. It's your own note, which iCloud sync brings here."])
    }

    @Test
    func aShareThatCantBeAcceptedSaysWhy() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        app.system.choosesWorkspace = "Notes"
        let failing = ShareInvitation(note: SharedNoteLink(root: Self.sharedRoot, title: nil, isOwner: false)) {
            throw CloudKitShareError.notANote
        }

        _ = await model.receive(failing, suggesting: nil, in: nil, system: app.system)

        #expect(app.system.notices == ["Markneat couldn't open the shared note. " + CloudKitShareError.notANote.localizedDescription])
        sync.stop()
    }

    @Test
    func aLinkOpenedAgainForANoteWithItsPlaceAsksNothing() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && !sync.sharedNoteWorkspaces.isEmpty }
        let placement = SyncPayloads.Placement(owner: "owner", zone: "workspace-notes", root: "file-plan", workspace: work.id.rawValue, folder: "")
        sync.store?.update { $0.placements[SyncRecordID.placement(of: Self.sharedRoot).name] = placement }
        var accepts = 0

        _ = await model.receive(invitation { accepts += 1 }, suggesting: nil, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions.isEmpty)
        #expect(accepts == 1, "Accepted again, as after being taken out and invited back")
        #expect(app.system.notices == ["“Plan” isn't on this device yet. It appears in “Work” once iCloud sync brings it."])

        // Opened again from the link as it launches Markneat, before sync connects.
        sync.stop()
        model.start()
        _ = await model.receive(invitation(), suggesting: nil, in: nil, system: app.system)
        #expect(app.system.workspaceQuestions.isEmpty)
        sync.stop()
    }

    @Test
    func aLinkForANoteWithItsPlaceAsksOnlyToTurnOnWorkspaceSync() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        app.services.settings.update { $0.syncsWorkspaces = false }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.store != nil }
        let placement = SyncPayloads.Placement(owner: "owner", zone: "workspace-notes", root: "file-plan", workspace: work.id.rawValue, folder: "")
        sync.store?.update { $0.placements[SyncRecordID.placement(of: Self.sharedRoot).name] = placement }
        app.system.choosesWorkspace = "Work"

        _ = await model.receive(invitation(), suggesting: .notes, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions == [
            FakeSystem.WorkspaceQuestion(title: "Plan", offered: ["Work"], suggested: work.id, turningOnSync: true)
        ])
        #expect(model.syncsWorkspaces)
        #expect(app.system.notices == ["“Plan” isn't on this device yet. It appears in “Work” once iCloud sync brings it."])
        sync.stop()
    }

    @Test
    func aLinkForANotePlacedInAWorkspaceNotHereOffersThemAll() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let work = try app.services.workspaces.create(named: "Work")
        app.services.settings.update { $0.syncsWorkspaces = false }
        let sync = WorkspaceSync.stubbed(for: app)
        let model = model(app, sync: sync)
        model.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.store != nil }
        // Placed by another Mac in a workspace this one hasn't received, as it never synced workspaces.
        let elsewhere = SyncPayloads.Placement(owner: "owner", zone: "workspace-notes", root: "file-plan", workspace: "trips", folder: "")
        sync.store?.update { $0.placements[SyncRecordID.placement(of: Self.sharedRoot).name] = elsewhere }

        _ = await model.receive(invitation(), suggesting: work.id, in: nil, system: app.system)

        #expect(app.system.workspaceQuestions == [
            FakeSystem.WorkspaceQuestion(title: "Plan", offered: ["Notes", "Work"], suggested: work.id, turningOnSync: true)
        ])
        sync.stop()
    }

    @Test
    func theOwnersLinkOpensTheirNote() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let sync = WorkspaceSync.stubbed(for: app)
        app.services.iCloud = model(app, sync: sync)
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        try Data("# Plan\n".utf8).write(to: notes.appendingPathComponent("Plan.md"))
        app.services.iCloud.start()
        try await waitUntil { sync.isStarted && sync.status != .syncing && sync.store != nil }
        // As once it's synced: the stub's iCloud never ends a fetch whole, so nothing here is.
        let root = SyncRecordID(zone: .workspace(.notes), name: "file-plan")
        sync.store?.setEntry(root, SyncBaseStore.Entry(path: "Plan.md", isFolder: false))

        await app.services.router.receive(invitation(root, owner: true), system: app.system)

        #expect(app.opened.workspaces == [.internal(.notes)])
        #expect(app.services.router.takePendingRequest(for: .internal(.notes)) == .select("Plan.md"))
        #expect(app.system.notices.isEmpty)
        sync.stop()
    }
}
