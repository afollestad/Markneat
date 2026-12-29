import Foundation
import Testing

@testable import MarkneatKit

/// What another Mac adds to a folder by where it was before a move this Mac agreed, as one that hadn't seen the move
/// does: it goes where the folder went, unless another folder holds that name again, here or arriving.
extension WorkspaceSyncTests {
    /// C, still to fetch A's move of a folder, adds a note to it: the Macs that agreed the move put the note where the
    /// folder went, rather than making the old folder again, whether the move was their own or another's.
    @Test
    func aNoteAddedToAFolderByItsOldNameGoesWhereTheFolderWent() async throws {
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()
        await macC.sync()
        try macA.move("Folder", to: "Moved")
        await macA.sync()
        await macB.sync()

        try macC.write("new\n", "Folder/New.md")
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        await macB.sync()
        #expect(macB.folders() == ["Moved"], "B, which applied the move, doesn't make the old folder again")
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
            await macC.sync()
        }
        for mac in [macA, macB, macC] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Moved/Note.md": "v1\n", "Moved/New.md": "new\n"], "\(mac.name)")
            #expect(mac.folders() == ["Moved"], "\(mac.name)")
        }
    }

    /// As above, with the folder renamed in Finder here since it was last compared: listed first, the note follows it there
    /// rather than making the folder again where it was.
    @Test
    func aNoteAddedToAFolderByItsOldNameFollowsItsRenameInFinder() async throws {
        try macA.write("v1\n", "Folder/Note.md")
        await syncBoth()
        try macA.move("Folder", to: "Moved")
        await macA.sync()
        try macB.write("new\n", "Folder/New.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()

        try macA.move("Moved", to: "Renamed")
        await macA.sync.syncNow()
        #expect(macA.folders() == ["Renamed"])
        #expect(macA.files() == ["Welcome.md": WelcomeTemplate.markdown, "Renamed/Note.md": "v1\n", "Renamed/New.md": "new\n"])
    }

    /// A folder made again at a moved one's old name, as a new `Inbox` once the old one is `Inbox 2023`, takes what's made
    /// in it, arriving with it or later, rather than the moved one taking it by that name.
    @Test
    func aFolderMadeAtAMovedOnesOldNameTakesWhatsMadeInIt() async throws {
        try macA.write("v1\n", "Inbox/Note.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2023")
        await macA.sync()
        await macB.sync()

        try macA.write("new\n", "Inbox/Sub/New.md")
        await macA.sync()
        await macB.sync()
        try macB.write("more\n", "Inbox/More.md")
        await macB.sync()
        await macA.sync()
        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Inbox 2023/Note.md": "v1\n", "Inbox/Sub/New.md": "new\n", "Inbox/More.md": "more\n"
        ]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Inbox", "Inbox/Sub", "Inbox 2023"], "\(mac.name)")
        }
    }

    /// A folder made at the old name here, not sent yet, takes what comes by that name, as one agreed there does.
    @Test
    func aFolderMadeHereAtAMovedOnesOldNameTakesWhatComesByItBeforeItsSent() async throws {
        try macA.write("v1\n", "Inbox/Note.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2025")
        await macA.sync()
        try macB.write("todo\n", "Inbox/Todo.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()

        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Inbox"), withIntermediateDirectories: true)
        await macA.sync()
        #expect(macA.read("Inbox/Todo.md") == "todo\n")
        #expect(macA.read("Inbox 2025/Todo.md") == nil)
    }

    /// Archived yearly, a new `Inbox` moved in turn: what comes by the name goes to the folder last moved from it, not to
    /// the first, whose claim to the name ended when the new one was agreed there.
    @Test
    func aNoteAddedByAnOldNameGoesToTheFolderLastMovedFromIt() async throws {
        try macA.write("v1\n", "Inbox/Note.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2025")
        await macA.sync()
        await macB.sync()
        try macA.write("v2\n", "Inbox/Note.md")
        await macA.sync()
        await macB.sync()
        try macA.move("Inbox", to: "Inbox 2026")
        await macA.sync()

        try macB.write("todo\n", "Inbox/Todo.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
        }
        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Inbox 2025/Note.md": "v1\n", "Inbox 2026/Note.md": "v2\n", "Inbox 2026/Todo.md": "todo\n"
        ]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Inbox 2025", "Inbox 2026"], "\(mac.name)")
        }
    }

    /// B deletes the new `Inbox` as A adds to it: the addition stays there, as one beats a deletion, rather than going to
    /// the folder that left the name before the new one held it.
    @Test
    func aNoteAddedToAFolderDeletedElsewhereAtAMovedOnesOldNameStaysThere() async throws {
        try macA.write("v1\n", "Inbox/Note.md")
        await syncBoth()
        try macA.move("Inbox", to: "Inbox 2025")
        await macA.sync()
        await macB.sync()
        try macA.write("v2\n", "Inbox/Other.md")
        await macA.sync()
        await macB.sync()

        try FileManager.default.removeItem(at: macB.folder().appendingPathComponent("Inbox"))
        await macB.sync.reconcile(.notes)
        try macA.write("new\n", "Inbox/New.md")
        await macA.sync()
        for _ in 0..<2 {
            await macB.sync()
            await macA.sync()
        }
        for mac in [macA, macB] {
            #expect(mac.files() == ["Welcome.md": WelcomeTemplate.markdown, "Inbox 2025/Note.md": "v1\n", "Inbox/New.md": "new\n"], "\(mac.name)")
            #expect(mac.folders() == ["Inbox", "Inbox 2025"], "\(mac.name)")
        }
    }

    /// As above, with a folder in the moved one: C, which saw none of it, adds a note to that by its old place, and every
    /// Mac puts it there, whether it moved the folder or it was carried with the one holding it, and with a new `Inbox`;
    /// also when the folder in it was renamed in the same change, which a Mac applying both carries there first.
    @Test(arguments: [false, true])
    func aNoteAddedToAFolderInAMovedOneByItsOldPlaceGoesWhereItWentOnEveryMac(renamedToo: Bool) async throws {
        let ideas = renamedToo ? "Inbox 2025/Old Ideas" : "Inbox 2025/Ideas"
        let macC = SyncTestMac(cloud: cloud, name: "Mac C")
        defer { macC.cleanUp() }
        await macC.start()
        try macA.write("x\n", "Inbox/Ideas/X.md")
        await syncBoth()
        await macC.sync()
        try macA.move("Inbox", to: "Inbox 2025")
        if renamedToo {
            try macA.move("Inbox 2025/Ideas", to: ideas)
        }
        await macA.sync()
        await macB.sync()
        try macA.write("v2\n", "Inbox/Note.md")
        await macA.sync()
        await macB.sync()

        try macC.write("y\n", "Inbox/Ideas/Y.md")
        await macC.sync.reconcile(.notes)
        macC.transport.sendBatch()
        for _ in 0..<2 {
            await macB.sync()
            await macA.sync()
            await macC.sync()
        }
        let expected = ["Welcome.md": WelcomeTemplate.markdown, ideas + "/X.md": "x\n", ideas + "/Y.md": "y\n", "Inbox/Note.md": "v2\n"]
        for mac in [macA, macB, macC] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Inbox", "Inbox 2025", ideas], "\(mac.name)")
        }
    }

    /// As above, on the Mac that made both: a new `Inbox` goes out in a send ahead of the old one's move, and the name is the
    /// new one's all the same, as on the Macs applying them; after another move, too.
    @Test
    func aMovedFoldersOldNameIsTheNewFoldersWhicheverSaveIsConfirmedFirst() async throws {
        try macA.write("v1\n", "Inbox/Note.md")
        try macA.write("a\n", "Archive/A.md")
        try macA.write("b\n", "Old/B.md")
        await syncBoth()
        try macA.move("Old", to: "Older")
        await macA.sync()
        try macA.move("Inbox", to: "Archive/Inbox")
        await macA.sync.reconcile(.notes)
        try macA.write("other\n", "Inbox/Other.md")
        try await send(["Inbox"], from: macA)
        await macA.sync()
        await macB.sync()

        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Inbox"))
        await macA.sync()
        try macB.write("new\n", "Inbox/New.md")
        await macB.sync.reconcile(.notes)
        macB.transport.sendBatch()
        for _ in 0..<2 {
            await macA.sync()
            await macB.sync()
        }
        let expected = [
            "Welcome.md": WelcomeTemplate.markdown, "Archive/A.md": "a\n", "Archive/Inbox/Note.md": "v1\n", "Inbox/New.md": "new\n",
            "Older/B.md": "b\n"
        ]
        for mac in [macA, macB] {
            #expect(mac.files() == expected, "\(mac.name)")
            #expect(mac.folders() == ["Archive", "Archive/Inbox", "Inbox", "Older"], "\(mac.name)")
        }
    }
}
