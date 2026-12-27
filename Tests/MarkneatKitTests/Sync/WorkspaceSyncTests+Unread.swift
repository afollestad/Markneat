import Foundation
import Testing

@testable import MarkneatKit

/// A launch that can't read what sync keeps, as by a push before the device's first unlock.
extension WorkspaceSyncTests {
    /// The kept file, from sync's folder, or the workspaces' list.
    @Test(arguments: ["state.json", "Zones", "account", "workspaces.json"])
    func syncWaitsUntilWhatItKeepsReads(kept: String) async throws {
        try macA.write("Plan\n", "Plan.md")
        setPinned(true, "Plan.md", on: macA)
        await syncBoth()
        await syncBoth()
        let account = try macA.profile.syncDirectory.appendingPathComponent(SyncBaseStore.folderName(for: #require(cloud.account)))
        var files = [macA.profile.syncDirectory.appendingPathComponent("account")]
        switch kept {
        case "state.json": files = [account.appendingPathComponent(kept)]
        case "Zones": files = try FileManager.default.contentsOfDirectory(at: account.appendingPathComponent(kept), includingPropertiesForKeys: nil)
        case "workspaces.json": files = [macA.profile.workspaceRegistryURL]
        default: break
        }
        let setMode = { (mode: Int) in
            for file in files {
                try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: file.path)
            }
        }
        let before = try files.map { try Data(contentsOf: $0) }
        try setMode(0o000)
        await macA.restart()
        #expect(macA.sync.store == nil)
        try setMode(0o600)
        #expect(try files.map { try Data(contentsOf: $0) } == before)

        try macA.write("Plan again\n", "Plan.md")
        await syncBoth()
        await syncBoth()
        #expect(macA.sync.store?.state.recordsLost == false)
        #expect(macB.files() == macA.files())
        #expect(macB.read("Plan.md") == "Plan again\n")
        #expect(macB.host.pins[.notes] == ["Plan.md"])
    }
}
