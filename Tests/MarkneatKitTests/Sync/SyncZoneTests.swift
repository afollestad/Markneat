import Foundation
import Testing

@testable import MarkneatKit

struct SyncZoneTests {
    @Test(arguments: [
        SyncZone.library,
        .workspace(.notes),
        .shared(owner: "_aidan", workspace: .notes),
        .shared(owner: "_aidan", workspace: WorkspaceID(rawValue: "0b5c2e4a-1f7d-4c3e-9a8b-6d2f1e0c9b7a"))
    ])
    func aStorageKeyNamesItsZone(_ zone: SyncZone) {
        #expect(SyncZone(storageKey: zone.storageKey) == zone)
    }

    @Test(arguments: ["_aidan+library", "+workspace-notes", "_a/b+workspace-notes", "_a+b+workspace-notes", "workspace-Notes", "shared"])
    func aKeySyncNeverMakesNamesNoZone(_ key: String) {
        #expect(SyncZone(storageKey: key) == nil)
    }

    @Test
    func aSharedZoneIsNoneOfThisAccountsWorkspaces() {
        let shared = SyncZone.shared(owner: "_aidan", workspace: .notes)

        #expect(shared.name == SyncZone.workspace(.notes).name)
        #expect(shared.storageKey != SyncZone.workspace(.notes).storageKey)
        #expect(shared.workspace == nil)
        let id = SyncRecordID(zone: shared, name: "record")
        #expect(SyncRecordType.allCases.filter { SyncRecord(id: id, type: $0, payload: Data()).belongs(in: shared) } == [.file])
    }

    @Test(arguments: [(nil, true), (.thisAccount, true), (.account("_someone"), false)] as [(SyncEditor?, Bool)])
    func aWorkspacesNameAndFoldersCountUnlessAnotherAccountSavedThem(editor: SyncEditor?, counts: Bool) {
        let zone = SyncZone.workspace(.notes)
        for type in [SyncRecordType.workspace, .folder] {
            let record = SyncRecord(id: SyncRecordID(zone: zone, name: "record"), type: type, payload: Data(), modifiedBy: editor)
            #expect(record.belongs(in: zone) == counts)
        }
    }
}
