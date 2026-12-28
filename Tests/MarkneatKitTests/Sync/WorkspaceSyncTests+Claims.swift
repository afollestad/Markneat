import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Files a workspace's folder holds for another sync (`SyncClaimSource`), as a shared note placed here, which this one
/// never sends.
extension WorkspaceSyncTests {
    /// Another device's disk may tell `Paßwords.md` from `Passwords.md`, which APFS doesn't.
    @Test
    func aFileNamedMuchLikeASyncedOneGoesBesideIt() async throws {
        try macA.write("mine\n", "Passwords.md")
        await syncBoth()
        let theirs = SyncPayloads.File(path: "Paßwords.md", digest: SyncDigest.of(Data("theirs\n".utf8)), size: 7)
        cloud.plant(SyncRecord(
            id: .make(.file, in: .workspace(.notes)), type: .file, payload: SyncPayloads.encode(theirs), content: .inline(Data("theirs\n".utf8))
        ))
        await settle()

        for mac in [macA, macB] {
            #expect(Set(mac.files().values).isSuperset(of: ["mine\n", "theirs\n"]))
            #expect(!mac.files().keys.contains { $0.contains("Conflict") })
        }
    }

    @Test
    func claimedFilesNeverGoUpNorFoldersHoldingOnlyThem() async throws {
        let claims = TestClaimSource(macA)
        try claims.claim("Shared/Plan.md", "shared")
        try claims.claim("Shared/assets/map.png", "map")
        try claims.claim("Trips/Plan.md", "shared too")
        try claims.claim("Drafts/Plan.md", "shared again")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Drafts/Empty"), withIntermediateDirectories: true)
        try macA.write("mine", "Trips/Notes.md")
        try macA.write("mine too", "Mine.md")
        await syncBoth()

        #expect(cloudFiles == ["Trips/Notes.md": "mine", "Mine.md": "mine too"])
        #expect(cloudFolders == ["Trips", "Drafts", "Drafts/Empty"])
        #expect(macB.files().filter { $0.key != WelcomeTemplate.fileName } == ["Trips/Notes.md": "mine", "Mine.md": "mine too"])

        // A folder that synced stays, though it holds only what's claimed now, and renamed too.
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trips/Notes.md"))
        await syncBoth()
        #expect(cloudFolders == ["Trips", "Drafts", "Drafts/Empty"])
        try macA.move("Trips", to: "Travel")
        await syncBoth()
        #expect(cloudFolders == ["Travel", "Drafts", "Drafts/Empty"])
    }

    @Test
    func aFolderAnotherMacDeletedThatHoldsOnlyClaimsHereStaysGone() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Trips/Plan.md", "shared")
        try macA.write("mine", "Trips/Notes.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Trips"))
        await syncBoth()

        #expect(cloudFolders.isEmpty)
        #expect(macB.folders().isEmpty)
        #expect(macA.read("Trips/Plan.md") == "shared")
        #expect(claims.claims[.notes]?[id]?.path == "Trips/Plan.md")
    }

    @Test
    func aClaimPlacedWhereADeletionNotYetComparedWasStaysClaimed() async throws {
        try macA.write("mine", "Plan.md")
        await syncBoth()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        macA.sync.claimsChanged(in: .notes)
        await syncBoth()

        #expect(cloudFiles.isEmpty)
        #expect(macB.files().filter { $0.key != WelcomeTemplate.fileName }.isEmpty)
        #expect(claims.claims[.notes]?[id]?.path == "Plan.md")
    }

    /// APFS opens it as the claimed file.
    @Test
    func aFileNamedMuchLikeAClaimedOneGoesBesideIt() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Passwords.md", "shared")
        await macA.sync()
        try macB.write("mine", "Paßwords.md")
        await syncBoth()

        #expect(macA.read("Passwords.md") == "shared")
        #expect(claims.claims[.notes]?[id]?.path == "Passwords.md")
        #expect(macA.files().filter { $0.value == "mine" }.keys.sorted() == ["Paßwords 2.md"])
    }

    @Test
    func aClaimFollowsItsFileMovedAndEditedInFinder() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        await syncBoth()

        try macA.write("edited", "Plan.md")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Moved"), withIntermediateDirectories: true)
        try macA.move("Plan.md", to: "Moved/Plan.md")
        await syncBoth()

        #expect(claims.claims[.notes]?[id]?.path == "Moved/Plan.md")
        #expect(claims.claims[.notes]?[id]?.digest == SyncDigest.of(Data("edited".utf8)))
        #expect(cloudFiles.isEmpty)
        #expect(cloudFolders.isEmpty)
    }

    @Test
    func claimsFollowAFolderAnotherMacRenamed() async throws {
        try macA.write("mine", "Trips/Notes.md")
        await syncBoth()
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Trips/Plan.md", "shared")
        await macA.sync()

        try macB.move("Trips", to: "Travel")
        await macB.sync()
        await macA.sync.syncNow()

        #expect(macA.read("Travel/Plan.md") == "shared")
        #expect(claims.claims[.notes]?[id]?.path == "Travel/Plan.md")
        await syncBoth()
        #expect(cloudFiles == ["Travel/Notes.md": "mine"])
    }

    @Test
    func claimsFollowAMoveMarkneatMakesAtOnce() async throws {
        let claims = TestClaimSource(macA)
        let plan = try claims.claim("Shared/Plan.md", "shared")
        let map = try claims.claim("Shared/map.png", "map")
        await syncBoth()

        let sync: WorkspaceSync = macA.sync
        let heard = sync.movesHeard
        let files = FileOperations(trash: macA.profile.trash)
        _ = try files.rename(macA.folder().appendingPathComponent("Shared"), to: "Kept")
        _ = try files.rename(macA.folder().appendingPathComponent("Kept/map.png"), to: "chart.png")
        let listed = sync.appliedGeneration[.workspace(.notes)]
        try await waitUntil { sync.movesHeard >= heard + 2 }

        // A listing made meanwhile would put them back.
        #expect(sync.appliedGeneration[.workspace(.notes)] != listed)
        #expect(claims.claims[.notes]?[plan]?.path == "Kept/Plan.md")
        #expect(claims.claims[.notes]?[map]?.path == "Kept/chart.png")
        await syncBoth()
        #expect(cloudFiles.isEmpty)
    }

    @Test(arguments: [false, true])
    func anotherMacsFileArrivingAtAClaimedPathGoesBesideIt(claimsLost: Bool) async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        await macA.sync()
        claims.isLost = claimsLost

        try macB.write("mine", "Plan.md")
        await syncBoth()
        if claimsLost {
            // It waits until they're known.
            #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Plan.md": "shared"])
            claims.isLost = false
            macA.sync.claimsChanged(in: .notes)
            await syncBoth()
        }

        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Plan.md": "shared", "Plan 2.md": "mine"])
        #expect(claims.claims[.notes]?[id]?.path == "Plan.md")
        #expect(cloudFiles == ["Plan 2.md": "mine"])
    }

    @Test
    func aMergeWhileClaimsCantBeKnownWaitsForThemRatherThanKeepingCopies() async throws {
        try macA.write("x\n", "X.md")
        await syncBoth()
        let claims = TestClaimSource(macB)
        claims.isLost = true
        macB.sync.forgetToMerge(.notes, refetching: true)
        await macB.sync()

        claims.isLost = false
        macB.sync.claimsChanged(in: .notes)
        await syncBoth()

        #expect(macB.files().keys.sorted() == ["Welcome.md", "X.md"])
        #expect(cloud.files(in: .notes).keys.sorted() == ["Welcome.md", "X.md"])
    }

    @Test
    func aCopyMadeOfAClaimedFileStaysThePersonsOnceTheOriginalIsTrashed() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        await syncBoth()

        let folder = macA.folder()
        try FileManager.default.copyItem(at: folder.appendingPathComponent("Plan.md"), to: folder.appendingPathComponent("Plan copy.md"))
        try FileManager.default.removeItem(at: folder.appendingPathComponent("Plan.md"))
        await syncBoth()

        #expect(claims.claims[.notes]?[id] == nil)
        #expect(cloudFiles == ["Plan copy.md": "shared"])
    }

    /// `copied`: a copy of the claimed note, else another note given its name. Saved in Markneat, either is a file no entry names.
    @Test(arguments: [false, true])
    func anEditedNoteOfThePersonsOwnStaysTheirsOnceAClaimedOneIsTrashed(copied: Bool) async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        try macA.write("draft", "Draft.md")
        await syncBoth()

        let (plan, draft) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Draft.md"))
        if copied {
            try FileManager.default.removeItem(at: draft)
            try FileManager.default.copyItem(at: plan, to: draft)
        }
        try CoordinatedFiles.write(Data("private".utf8), to: draft)
        try FileManager.default.removeItem(at: plan)
        if !copied {
            try macA.move("Draft.md", to: "Plan.md")
        }
        await syncBoth()

        #expect(claims.claims[.notes]?[id] == nil)
        #expect(cloudFiles == [copied ? "Draft.md" : "Plan.md": "private"])
    }

    @Test
    func aClaimedFileMovedOverAnotherReplacingItStaysItsOwnClaims() async throws {
        let claims = TestClaimSource(macA)
        let alice = try claims.claim("Trips/Plan.md", "Alice's")
        let bob = try claims.claim("Work/Plan.md", "Bob's")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Work/Plan.md"))
        try macA.move("Trips/Plan.md", to: "Work/Plan.md")
        await syncBoth()

        #expect(claims.claims[.notes]?[alice]?.path == "Work/Plan.md")
        #expect(claims.claims[.notes]?[bob] == nil)
        #expect(cloudFiles.isEmpty)
    }

    @Test(arguments: [false, true])
    func claimedFilesSwappedOrMovedOverAnotherWithANewFileBehindStayTheirClaims(swapped: Bool) async throws {
        let claims = TestClaimSource(macA)
        let alice = try claims.claim("Trips/Plan.md", "Alice's")
        let bob = try claims.claim("Work/Plan.md", "Bob's")
        await syncBoth()

        if swapped {
            try macA.move("Trips/Plan.md", to: "Swap.md")
            try macA.move("Work/Plan.md", to: "Trips/Plan.md")
            try macA.move("Swap.md", to: "Work/Plan.md")
        } else {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Trips/Plan.md"))
            try macA.move("Work/Plan.md", to: "Trips/Plan.md")
            try macA.write("mine", "Work/Plan.md")
        }
        await syncBoth()

        #expect(claims.claims[.notes]?[bob]?.path == "Trips/Plan.md")
        #expect(claims.claims[.notes]?[alice]?.path == (swapped ? "Work/Plan.md" : nil))
        #expect(cloudFiles == (swapped ? [:] : ["Work/Plan.md": "mine"]))
    }

    @Test
    func aClaimStaysWithItsPathWhenAnEditorKeepsTheOriginalAsABackup() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        await syncBoth()

        try macA.move("Plan.md", to: "Plan.md~")
        try macA.write("edited", "Plan.md")
        await syncBoth()

        #expect(claims.claims[.notes]?[id]?.path == "Plan.md")
        #expect(cloudFiles == ["Plan.md~": "shared"])
    }

    @Test
    func aNoteGivenAClaimsNameIsThePersonsOwn() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        await syncBoth()

        try macA.move("Plan.md", to: "Party.md")
        try macA.write("mine", "Plan.md")
        await syncBoth()

        #expect(claims.claims[.notes]?[id]?.path == "Party.md")
        #expect(cloudFiles == ["Plan.md": "mine"])
    }

    @Test
    func aFileOfThisSyncMovedOntoAClaimsPathStaysItsOwn() async throws {
        let claims = TestClaimSource(macA)
        let id = try claims.claim("Plan.md", "shared")
        try macA.write("mine", "Mine.md")
        await syncBoth()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
        try macA.move("Mine.md", to: "Plan.md")
        await syncBoth()

        #expect(claims.claims[.notes]?[id] == nil)
        #expect(cloudFiles == ["Plan.md": "mine"])
        #expect(macB.files().filter { $0.key != WelcomeTemplate.fileName } == ["Plan.md": "mine"])
    }

    @Test
    func aClaimChangingMakesItsWorkspaceListAgain() {
        let sync: WorkspaceSync = macA.sync
        let listed = sync.appliedGeneration[.workspace(.notes)]
        sync.dirtyWorkspaces = []

        sync.claimsChanged(in: .notes)

        #expect(sync.appliedGeneration[.workspace(.notes)] != listed)
        #expect(sync.dirtyWorkspaces == [.notes])
    }

    @Test
    func whileClaimsCantBeKnownNothingNewGoesUp() async throws {
        try macA.write("mine", "Mine.md")
        await syncBoth()
        let claims = TestClaimSource(macA)
        claims.isLost = true
        try macA.write("edited", "Mine.md")
        try macA.write("new", "New.md")
        try macA.write("shared", "Plan.md")
        await syncBoth()
        #expect(cloudFiles == ["Mine.md": "edited"])

        claims.isLost = false
        try claims.claim("Plan.md", "shared")
        macA.sync.claimsChanged(in: .notes)
        await syncBoth()
        #expect(cloudFiles == ["Mine.md": "edited", "New.md": "new"])
    }

    private var cloudFiles: [String: String] {
        cloud.files(in: .notes).filter { $0.key != WelcomeTemplate.fileName }
    }

    private var cloudFolders: Set<String> {
        Set(cloud.records.values.filter { $0.type == .folder && $0.id.zone == .workspace(.notes) }.compactMap {
            SyncPayloads.decode(SyncPayloads.Folder.self, from: $0.payload)?.path
        })
    }
}

/// Claims kept in memory, as the shared notes' sync keeps them in its store.
@MainActor
final class TestClaimSource: SyncClaimSource {
    private let mac: SyncTestMac
    var claims: [WorkspaceID: [SyncRecordID: SyncBaseStore.Entry]] = [:]
    var isLost = false

    init(_ mac: SyncTestMac) {
        self.mac = mac
        mac.sync.claimSource = self
    }

    /// Claims a file, then writes it, as the shared notes' sync does.
    @discardableResult
    func claim(_ path: String, _ text: String, in workspace: WorkspaceID = .notes) throws -> SyncRecordID {
        let id = SyncRecordID.make(.file, in: .shared(owner: "owner", workspace: workspace))
        claims[workspace, default: [:]][id] = .init(path: path, isFolder: false)
        let url = try mac.write(text, path, in: workspace)
        let item = WorkspaceScanner.item(at: url, path: path)
        claims[workspace]?[id] = .init(
            path: path, isFolder: false, digest: SyncDigest.of(Data(text.utf8)), size: item?.size, modified: item?.modified, fileID: item?.fileID
        )
        return id
    }

    func claims(in workspace: WorkspaceID) -> [SyncRecordID: SyncBaseStore.Entry]? {
        return isLost ? nil : claims[workspace] ?? [:]
    }

    func root(of id: SyncRecordID) -> SyncRecordID? {
        id
    }

    func claimsFound(_ found: [SyncRecordID: SyncBaseStore.Entry?], in workspace: WorkspaceID, movedHere: Bool) {
        for (id, entry) in found {
            claims[workspace, default: [:]][id] = entry
        }
    }
}
