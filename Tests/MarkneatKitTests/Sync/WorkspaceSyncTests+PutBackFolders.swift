import Foundation
@testable import MarkneatKit
import Testing

/// Workspaces whose folder isn't the one sync last knew.
extension WorkspaceSyncTests {
    /// As from a backup that keeps no extended attributes.
    @Test
    func aWorkspaceFolderPutBackWithoutAllItHeldDeletesNothing() async throws {
        let work = try macA.registry.create(named: "Work")
        try macA.write("x\n", "X.md", in: work.id)
        try macA.write("y\n", "Y.md", in: work.id)
        await syncBoth()
        let folder = macB.folder(work.id)
        try FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try macB.write("x\n", "X.md", in: work.id)
        await macB.sync()

        await macB.restart()
        await macB.sync()
        await macA.sync()
        #expect(macA.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
        #expect(macB.files(in: work.id) == ["X.md": "x\n", "Y.md": "y\n"])
    }

    /// Deleted and put back once, the template syncs as any other note does.
    @Test
    func anUntouchedWelcomePutBackWithItsFolderTakesAnEditMadeElsewhere() async throws {
        await syncBoth()
        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Welcome.md"))
        await macB.sync.reconcile(.notes)
        try macB.write(WelcomeTemplate.markdown, "Welcome.md")
        await macB.sync()
        await syncBoth()
        #expect(cloud.fileID("Welcome.md") != .notesWelcome)
        macB.sync.stop()
        try FileManager.default.removeItem(at: macB.folder())
        try FileManager.default.createDirectory(at: macB.folder(), withIntermediateDirectories: false)
        try macB.write(WelcomeTemplate.markdown, "Welcome.md")
        let edited = WelcomeTemplate.markdown + "mine\n"
        try macA.write(edited, "Welcome.md")
        await macA.sync()

        await macB.restart()
        await macB.sync()
        await syncBoth()
        #expect(macA.files() == ["Welcome.md": edited])
        #expect(macB.files() == ["Welcome.md": edited])
    }

    /// Notes is made again as on a first launch, over what sync keeps of it.
    @Test
    func aLostListAndItsFoldersKeepWhatNotesHeld() async throws {
        try macA.write("x\n", "X.md")
        try macA.write("# Groceries\n", "Welcome.md")
        await syncBoth()
        try FileManager.default.removeItem(at: macB.profile.workspacesDirectory)
        try FileManager.default.removeItem(at: macB.profile.workspaceRegistryURL)

        await macB.restart()
        await macB.sync()
        await macA.sync()
        #expect(macA.files() == ["X.md": "x\n", "Welcome.md": "# Groceries\n"])
        #expect(macB.files() == ["X.md": "x\n", "Welcome.md": "# Groceries\n"])
    }
}
