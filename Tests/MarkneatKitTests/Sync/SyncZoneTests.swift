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
        #expect(SyncRecordType.allCases.filter { $0.belongs(in: shared) } == [.file])
    }
}
