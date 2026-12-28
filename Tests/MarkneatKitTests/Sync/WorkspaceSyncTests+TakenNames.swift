import Foundation
import Testing

@testable import MarkneatKit

/// A name one item had, given to another before sync looked again. `closed`: with Markneat closed meanwhile.
extension WorkspaceSyncTests {
    @Test(arguments: [false, true])
    func aNoteGivenASharedOnesNameStaysOutOfItsShare(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            try macA.move("Plan.md", to: "Party.md")
            try macA.write("private\n", "Plan.md")
        }

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(cloud.fileID("Party.md") == root)
        #expect(try cloud.record(#require(cloud.fileID("Plan.md")))?.parent == nil)
        #expect(macB.files() == macA.files())
        #expect(macB.read("Plan.md") == "private\n")
    }

    @Test(arguments: [false, true])
    func aFolderGivenASharedNotesFoldersNameStaysOutOfItsShare(closed: Bool) async throws {
        try macA.write("![](map.png)\n", "Trip/Plan.md")
        try macA.write("map", "Trip/map.png")
        try macA.write("![](map.png) private\n", "Work/Plan.md")
        try macA.write("private", "Work/map.png")
        await syncBoth()
        let root = try await shareFromMacA("Trip/Plan.md")
        #expect(pathsInShare(of: root) == ["Trip/map.png"])

        try await whileNotLooking(closed) {
            try macA.move("Trip", to: "Old Trip")
            try macA.move("Work", to: "Trip")
        }

        #expect(cloud.record(root)?.content?.data() == Data("![](map.png)\n".utf8))
        #expect(pathsInShare(of: root) == ["Old Trip/map.png"])
        #expect(contentsInShare(of: root) == ["map"])
        #expect(macB.files() == macA.files())
        #expect(macB.read("Trip/map.png") == "private")
    }

    @Test(arguments: [false, true])
    func aSharedNoteThatSwapsNamesWithAPrivateOneKeepsItsText(closed: Bool) async throws {
        try macA.write("a\n", "A.md")
        try macA.write("b\n", "B.md")
        await syncBoth()
        let (first, second) = try (await shareFromMacA("A.md"), #require(cloud.fileID("B.md")))

        try await whileNotLooking(closed) {
            try macA.move("A.md", to: "C.md")
            try macA.move("B.md", to: "A.md")
            try macA.move("C.md", to: "B.md")
        }

        #expect(cloud.record(first)?.content?.data() == Data("a\n".utf8))
        #expect(cloud.record(second)?.content?.data() == Data("b\n".utf8))
        #expect(macB.files() == macA.files())
    }

    /// Saved in Markneat with sync off, which gives a file another identifier.
    @Test
    func aNoteGivenASharedOnesNameStaysOutOfItsShareOnceThatWasEdited() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(true) {
            try CoordinatedFiles.write(Data("# Plan\nmore\n".utf8), to: macA.folder().appendingPathComponent("Plan.md"))
            try macA.move("Plan.md", to: "Party.md")
            try macA.write("private\n", "Plan.md")
        }

        // Nothing tells it from an edited copy, so the shared one comes back beside it.
        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName }
            == ["Party.md": "# Plan\nmore\n", "Plan.md": "private\n", "Plan 2.md": "# Plan\n"])
        #expect(macB.files() == macA.files())
    }

    /// `edited`: saved too, with Markneat's sync off.
    @Test(arguments: ["Work/Plan.md", "Work/Now/Plan.md"], [false, true])
    func whatIsPutBackOutOfARenamedFolderStaysThere(note: String, edited: Bool) async throws {
        try macA.write("# Plan\n", note)
        try macA.write("old\n", "Work/Old.md")
        await syncBoth()
        let root = try await shareFromMacA(note)
        let item = note.split(separator: "/").count > 2 ? "Now" : "Plan.md"

        try await whileNotLooking(edited) {
            try macA.move("Work", to: "Archive")
            try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Work"), withIntermediateDirectories: false)
            try macA.move("Archive/" + item, to: "Work/" + item)
            if edited {
                try CoordinatedFiles.write(Data("# Plan\nmore\n".utf8), to: macA.folder().appendingPathComponent(note))
            }
        }

        let text = edited ? "# Plan\nmore\n" : "# Plan\n"
        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == [note: text, "Archive/Old.md": "old\n"])
        #expect(macB.files() == macA.files())
        #expect(cloud.fileID(note) == root)
    }

    @Test(arguments: ["Trip", "Old"], [false, true])
    func aFolderMovedIntoOneThatTakesItsNameGoesTheSameWayEverywhere(name: String, closed: Bool) async throws {
        try macA.write("trip\n", "Trip/P.md")
        try macA.write("work\n", "Work/Q.md")
        await syncBoth()

        try await whileNotLooking(closed) {
            try macA.move("Trip", to: "Work/" + name)
            try macA.move("Work", to: "Trip")
        }

        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Trip/\(name)/P.md": "trip\n", "Trip/Q.md": "work\n"])
        #expect(macB.files() == macA.files())
    }

    /// The shared note trashed, and a private one given its name, which goes out as itself.
    @Test(arguments: [false, true])
    func aNoteRenamedToATrashedSharedOnesNameStaysOutOfItsShare(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            try FileManager.default.removeItem(at: macA.folder().appendingPathComponent("Plan.md"))
            try macA.move("Draft.md", to: "Plan.md")
        }

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.read("Plan.md") == "private\n")
    }

    /// `savedFirst`: before it's renamed, else after.
    @Test(arguments: [false, true], [false, true])
    func anEditedNoteRenamedToATrashedSharedOnesNameStaysOutOfItsShare(savedFirst: Bool, closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("draft\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            try remove("Plan.md")
            if savedFirst {
                try save("private\n", "Draft.md")
            }
            try macA.move("Draft.md", to: "Plan.md")
            if !savedFirst {
                try save("private\n", "Plan.md")
            }
        }

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.read("Plan.md") == "private\n")
    }

    @Test(arguments: ["Plan.md.old", "Plan.txt"], [false, true])
    func aNoteGivenTheNameOfASharedOnePutAsideStaysOutOfItsShare(aside: String, closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            try macA.move("Plan.md", to: aside)
            try macA.move("Draft.md", to: "Plan.md")
        }

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macB.read("Plan.md") == "private\n")
    }

    /// Made with no connection, so the server never had it.
    @Test
    func anUnsentNoteRenamedToATrashedSharedOnesNameStaysOutOfItsShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        (macA.transport.failsFetch, macA.transport.failsSends) = (true, true)
        try macA.write("private\n", "Draft.md")
        await macA.sync()
        try remove("Plan.md")
        try macA.move("Draft.md", to: "Plan.md")
        await macA.sync()
        (macA.transport.failsFetch, macA.transport.failsSends) = (false, false)
        await settle()

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.read("Plan.md") == "private\n")
    }

    /// A copy keeps when the original was created, and saved in Markneat it's a file no entry names.
    @Test(arguments: [false, true], [false, true])
    func anEditedCopyOfATrashedSharedNoteStaysOutOfItsShare(copySynced: Bool, closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, mine) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Mine.md"))
        if copySynced {
            try FileManager.default.copyItem(at: plan, to: mine)
            await settle()
        }

        try await whileNotLooking(closed) {
            if !copySynced {
                try FileManager.default.copyItem(at: plan, to: mine)
            }
            try save("private\n", "Mine.md")
            try remove("Plan.md")
        }

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macA.sync.stopSharingQuestions.count == 1)
        #expect(macA.read("Mine.md") == "private\n")
    }

    @Test(arguments: [false, true])
    func anUneditedCopyOfATrashedSharedNoteStaysOutOfItsShare(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let (plan, mine) = (macA.folder().appendingPathComponent("Plan.md"), macA.folder().appendingPathComponent("Mine.md"))

        try await whileNotLooking(closed) {
            try FileManager.default.copyItem(at: plan, to: mine)
            try FileManager.default.moveItem(at: plan, to: macA.profile.applicationSupportDirectory.appendingPathComponent("Trashed.md"))
        }
        #expect(macA.sync.stopSharingQuestions.count == 1)
        try save("private\n", "Mine.md")
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
    }

    /// Trashed, then its name taken, before a compare; `fromDraft` by a copy of another note.
    @Test(arguments: [false, true], [false, true])
    func aNoteMadeAtATrashedSharedOnesPlaceStaysOutOfItsShare(closed: Bool, fromDraft: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let plan = macA.folder().appendingPathComponent("Plan.md")

        try await whileNotLooking(closed) {
            try FileManager.default.moveItem(at: plan, to: macA.profile.applicationSupportDirectory.appendingPathComponent("Trashed.md"))
            if fromDraft {
                try FileManager.default.copyItem(at: macA.folder().appendingPathComponent("Draft.md"), to: plan)
            } else {
                try macA.write("private\n", "Plan.md")
            }
        }
        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macA.files().values.contains("private\n"))
        #expect(macB.files() == macA.files())
    }

    /// As Vim keeps the file it replaced, given a folder for its backups, and Syncthing an earlier version.
    @Test(arguments: ["Backups/%Notes%Plan.md~", ".stversions/Plan~20260101-120000.md"])
    func aSharedNoteSavedWithABackupElsewhereIsStillShared(kept: String) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        let backup = macA.profile.applicationSupportDirectory.appendingPathComponent(kept)
        try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: macA.folder().appendingPathComponent("Plan.md"), to: backup)
        try macA.write("# Plan B\n", "Plan.md")
        await settle()
        #expect(cloud.record(root)?.content?.data() == Data("# Plan B\n".utf8))
        #expect(macA.files().keys.filter { $0.hasPrefix("Plan") } == ["Plan.md"])
    }

    /// By an app that renames by writing the new file, as Syncthing does while it keeps earlier versions.
    @Test(arguments: [false, true])
    func aSharedNoteRenamedWithABackupElsewhereIsStillShared(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try await whileNotLooking(closed) {
            try self.macA.write("# Plan\n", "Party.md")
            let backup = self.macA.folder().appendingPathComponent(".stversions/Plan~20260101-120000.md")
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: self.macA.folder().appendingPathComponent("Plan.md"), to: backup)
        }
        #expect(cloud.fileID("Party.md") == root)
        #expect(macA.sync.stopSharingQuestions.isEmpty)
    }

    /// The question about the trashed note is waiting as its name is taken.
    @Test
    func aNewNoteAtATrashedSharedOnesNameStaysOutOfItsShare() async throws {
        try macA.write("# Plan\n", "Plan.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try remove("Plan.md")
        await settle()
        #expect(macA.sync.stopSharingQuestions.count == 1)

        try macA.write("private\n", "Plan.md")
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(macA.files().values.contains("private\n"))
        #expect(macB.files() == macA.files())
    }

    @Test
    func someonesEditOfATrashedSharedNoteDoesntTakeInTheNoteGivenItsName() async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")
        try participantWrites("# Plan\ntheirs\n", "Plan.md")
        try remove("Plan.md")
        try macA.move("Draft.md", to: "Plan.md")
        await macA.sync.syncNow()
        await settle()

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\ntheirs\n".utf8))
        #expect(macA.files().values.contains("private\n"))
        #expect(macB.files() == macA.files())
    }

    @Test(arguments: [false, true])
    func foldersThatSwapNamesKeepTheirOwnNotes(closed: Bool) async throws {
        let notes = ["Trip/A.md": "trip\n", "Trip/In/Plan.md": "in trip\n", "Work/B.md": "work\n", "Work/In/Plan.md": "in work\n"]
        for (path, text) in notes {
            try macA.write(text, path)
        }
        await syncBoth()

        try await whileNotLooking(closed) {
            try macA.move("Trip", to: "T")
            try macA.move("Work", to: "Trip")
            try macA.move("T", to: "Work")
        }

        let swapped = ["Work/A.md": "trip\n", "Work/In/Plan.md": "in trip\n", "Trip/B.md": "work\n", "Trip/In/Plan.md": "in work\n"]
        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == swapped)
        #expect(macB.files() == macA.files())
    }

    @Test
    func aNotePutBackOutOfARenamedFolderMeetsAnEditFromElsewhere() async throws {
        try macA.write("shared\n", "Work/Plan.md")
        try macA.write("old\n", "Work/Old.md")
        await syncBoth()
        try macB.write("shared\nB\n", "Work/Plan.md")
        await macB.sync()

        try macA.move("Work", to: "Archive")
        try FileManager.default.createDirectory(at: macA.folder().appendingPathComponent("Work"), withIntermediateDirectories: false)
        try macA.move("Archive/Plan.md", to: "Work/Plan.md")
        await settle()

        #expect(macA.read("Work/Plan.md") == "shared\nB\n")
        #expect(macB.files() == macA.files())
    }

    /// As with a template kept beside it: a copy was created when its original was.
    @Test(arguments: [false, true])
    func aSharedNoteReplacedByACopyOfAnotherStaysShared(closed: Bool) async throws {
        try macA.write("old\n", "Agenda.md")
        try macA.write("blank\n", "Templates/Agenda.md")
        await syncBoth()
        let root = try await shareFromMacA("Agenda.md")

        try await whileNotLooking(closed) {
            try remove("Agenda.md")
            let template = macA.folder().appendingPathComponent("Templates/Agenda.md")
            try FileManager.default.copyItem(at: template, to: macA.folder().appendingPathComponent("Agenda.md"))
        }

        #expect(cloud.fileID("Agenda.md") == root)
        #expect(cloud.record(root)?.content?.data() == Data("blank\n".utf8))
        #expect(macA.files().filter { $0.key != WelcomeTemplate.fileName } == ["Agenda.md": "blank\n", "Templates/Agenda.md": "blank\n"])
    }

    struct Renames {
        /// Where the shared note goes, and the person's own one that takes its place, from `own`.
        let new, own, shared: String
    }

    /// As `git` renames files: each is written anew.
    @Test(arguments: [false, true], [
        Renames(new: "Party.md", own: "Draft.md", shared: "Plan.md"),
        Renames(new: "Old Trip/Plan.md", own: "Work/Plan.md", shared: "Trip/Plan.md")
    ])
    func aNoteWrittenAnewAtASharedOnesPlaceStaysOutOfItsShare(closed: Bool, paths: Renames) async throws {
        try macA.write("# Plan\n", paths.shared)
        try macA.write("private\n", paths.own)
        await syncBoth()
        let root = try await shareFromMacA(paths.shared)

        try await whileNotLooking(closed) {
            try remove(paths.shared)
            try remove(paths.own)
            try macA.write("# Plan\n", paths.new)
            try macA.write("private\n", paths.shared)
        }

        #expect(cloud.record(root)?.content?.data() == Data("# Plan\n".utf8))
        #expect(cloud.fileID(paths.new) == root)
        #expect(macB.files() == macA.files())
    }

    enum Rewrite: CaseIterable {
        /// The shared note goes, or is renamed and edited too.
        case removed, edited
    }

    @Test(arguments: [false, true], Rewrite.allCases)
    func aNoteWrittenAnewAtAChangedSharedOnesPlaceStaysOutOfItsShare(closed: Bool, change: Rewrite) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("private\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            try remove("Plan.md")
            try remove("Draft.md")
            if change == .edited {
                try macA.write("# Plan\nmore\n", "Party.md")
            }
            try macA.write("private\n", "Plan.md")
        }

        #expect(cloud.record(root)?.content?.data() != Data("private\n".utf8))
        #expect(macA.read("Plan.md") == "private\n")
        #expect(macB.files() == macA.files())
    }

    /// An old version kept beside it holds what the shared note did.
    @Test(arguments: [false, true])
    func anotherNotesTextSavedIntoASharedOneGoesOutInIt(closed: Bool) async throws {
        try macA.write("# Plan\n", "Plan.md")
        try macA.write("draft\n", "Draft.md")
        await syncBoth()
        let root = try await shareFromMacA("Plan.md")

        try await whileNotLooking(closed) {
            let old = macA.folder().appendingPathComponent("Plan old.md")
            try FileManager.default.copyItem(at: macA.folder().appendingPathComponent("Plan.md"), to: old)
            try save("draft\n", "Plan.md")
            try remove("Draft.md")
        }

        #expect(cloud.fileID("Plan.md") == root)
        #expect(cloud.record(root)?.content?.data() == Data("draft\n".utf8))
        #expect(macB.files() == macA.files())
    }

    /// As Markneat does, which gives a file another identifier.
    private func save(_ text: String, _ path: String) throws {
        try CoordinatedFiles.write(Data(text.utf8), to: macA.folder().appendingPathComponent(path))
    }

    private func remove(_ path: String) throws {
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent(path))
    }

    private func whileNotLooking(_ closed: Bool, _ change: () throws -> Void) async throws {
        if closed {
            macA.sync.stop()
        }
        try change()
        if closed {
            await macA.restart()
        }
        await settle()
    }
}
