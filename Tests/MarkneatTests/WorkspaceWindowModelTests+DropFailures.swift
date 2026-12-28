import Foundation
import MarkneatAppCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Drops some of whose items don't arrive.
extension WorkspaceWindowModelTests {
    @Test(arguments: [false, true])
    func aDropNamesEveryItemThatDidntArrive(copying: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let outside = try TemporaryFolder()
        defer { outside.cleanUp() }
        let fine = try outside.write("# Fine\n", to: "Fine.md")
        let gone = ["One.md", "Two.md"].map { outside.url.appendingPathComponent($0) }
        let notes = try Self.notes(in: app, files: [:])
        let window = await app.window(.internal(.notes))

        await window.drop([.outside(gone[0]), .outside(fine), .outside(gone[1])], into: "", copying: copying)

        #expect(FileManager.default.fileExists(atPath: notes.appendingPathComponent("Fine.md").path))
        let error = try #require(window.error)
        #expect(error.title == "Couldn't \(copying ? "Copy" : "Move") Everything")
        #expect(error.message.contains("“One.md”") && error.message.contains("“Two.md”"))
        await window.deactivate()
    }

    @Test
    func anotherWindowNamesEveryItemThatDidntLeaveIt() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["One.md": "# One\n", "Two.md": "# Two\n"])
        let other = try app.services.workspaces.create(named: "Trips")
        let (from, into) = (await app.window(.internal(.notes)), await app.window(.internal(other.id)))
        for name in ["One.md", "Two.md"] {
            try FileManager.default.removeItem(at: notes.appendingPathComponent(name))
        }

        await into.drop([.there(from, "One.md"), .there(from, "Two.md")], into: "", copying: false)

        #expect(into.error == nil)
        let message = try #require(from.error?.message)
        #expect(message.contains("“One.md”") && message.contains("“Two.md”"))
        await from.deactivate()
        await into.deactivate()
    }

    @Test
    func aDropNamesWhatDidntArriveAheadOfLinksLeftAsTheyWere() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let names = (1...9).map { "Day \($0).md" }
        let index = names.map { "[x](<\($0)>)\n" }.joined()
        var files = ["Index.md": index, "Archive/X.md": "x\n"]
        for name in names {
            files[name] = "# Day\n"
        }
        let notes = try Self.notes(in: app, files: files)
        let locked = notes.appendingPathComponent("Index.md").path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked) }
        let window = await app.window(.internal(.notes))
        try FileManager.default.removeItem(at: notes.appendingPathComponent("Day 9.md"))

        await window.drop(names.map { .here($0) }, into: "Archive", copying: false)

        let lines = try #require(window.error?.message.components(separatedBy: "\n"))
        #expect(lines.first?.hasPrefix("Couldn't Move “Day 9.md”") == true)
        #expect(lines.count == 5 && lines.last == "And 5 more.")
        await window.deactivate()
    }

    /// From this window's own drops, or two into another window.
    @Test(arguments: [false, true])
    func aDropThatFailsAsAnotherDoesWaitsForItsAlert(intoAnotherWindow: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let names = ["One.md", "Two.md"]
        let notes = try Self.notes(in: app, files: ["One.md": "1\n", "Two.md": "2\n", "Archive/X.md": "x\n"])
        let trips = try app.services.workspaces.create(named: "Trips")
        let (window, other) = (await app.window(.internal(.notes)), await app.window(.internal(trips.id)))
        for name in names {
            try FileManager.default.removeItem(at: notes.appendingPathComponent(name))
        }
        let drop: @MainActor (String) async -> Void = { name in
            await intoAnotherWindow
                ? other.drop([.there(window, name)], into: "", copying: false)
                : window.drop([.here(name)], into: "Archive", copying: false)
        }

        let drops = names.map { name in Task { await drop(name) } }
        for drop in drops {
            await drop.value
        }

        #expect(await Self.alerts(of: window).map(\.title).sorted() == ["Couldn't Move “One.md”", "Couldn't Move “Two.md”"])
        await window.deactivate()
        await other.deactivate()
    }

    @Test
    func aLongListOfFailuresIsCutShort() throws {
        let errors = (1...10).map { WorkspaceError("Couldn't Move “\($0).md”", message: "It's gone.") }
        let error = try #require(WorkspaceError.together(errors, "Move"))
        #expect(error.message.hasSuffix("Couldn't Move “8.md”: It's gone.\nAnd 2 more."))
        #expect(WorkspaceError.together([errors[0]], "Move") == errors[0])
    }

    @Test
    func aRenameThatFailsBehindADropLeavesItsAlert() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try Self.notes(in: app, files: ["One.md": "1\n", "Two.md": "2\n", "Three.md": "3\n", "Archive/X.md": "x\n"])
        let window = await app.window(.internal(.notes))
        try FileManager.default.removeItem(at: notes.appendingPathComponent("One.md"))

        let drop = Task { await window.drop([.here("One.md")], into: "Archive", copying: false) }
        while window.transferring == nil {
            await Task.yield()
        }
        window.beginRename("Three.md")
        await window.endRename("Three.md", to: "Two.md")
        await drop.value

        #expect(await Self.alerts(of: window).map(\.title) == ["Couldn't Move “One.md”", "Couldn't Rename “Three.md”"])
        await window.deactivate()
    }

    /// `redoing`: the links couldn't be rewritten from the start, or else only as the drop is undone.
    @Test(arguments: [false, true])
    func aDropsUndoAndRedoSayWhatWentWrongAtOnce(redoing: Bool) async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let files = ["One.md": "1\n", "Two.md": "2\n", "A.md": "[1](One.md)\n", "B.md": "[2](Two.md)\n", "Archive/X.md": "x\n"]
        let notes = try Self.notes(in: app, files: files)
        let window = await app.window(.internal(.notes))
        let manager = undoable(window)
        let linking = ["A.md", "B.md"].map { notes.appendingPathComponent($0).path }
        func setLocked(_ isLocked: Bool) throws {
            for path in linking {
                try FileManager.default.setAttributes([.immutable: isLocked], ofItemAtPath: path)
            }
        }
        defer { try? setLocked(false) }

        try setLocked(redoing)
        await asOneEvent(manager) { await window.drop([.here("One.md"), .here("Two.md")], into: "Archive", copying: false) }
        _ = await Self.alerts(of: window)
        try setLocked(true)
        await settle(window) { manager.undo() }
        if redoing {
            _ = await Self.alerts(of: window)
            await settle(window) { manager.redo() }
        }

        let alerts = await Self.alerts(of: window)
        #expect(alerts.map(\.title) == [redoing ? "Some Links Weren't Updated" : "Some Links Weren't Put Back"])
        #expect(alerts.first?.message.contains("“A.md”") == true && alerts.first?.message.contains("“B.md”") == true)
        await window.deactivate()
    }

    /// As from another drop, before the second is up.
    @Test
    func anErrorRightAfterOKWaitsItsTurn() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        ["One", "Two"].forEach { window.show(WorkspaceError($0, message: "")) }
        window.error = nil
        window.coverClosed()
        window.show(WorkspaceError("Three", message: ""))
        await window.errors.raising?.value
        #expect(await Self.alerts(of: window).map(\.title) == ["Two", "Three"])
        await window.deactivate()
    }

    /// Said before the sheet closes, as a move says it, or after, as an export does.
    @Test
    func errorsOfATransferWaitForItsSheetToClose() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = await app.window(.internal(.notes))
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips")
        window.show(WorkspaceError("One", message: ""))
        #expect(window.error == nil)
        window.folderTransfer = nil
        window.show(WorkspaceError("Two", message: ""))
        #expect(window.error == nil)
        await window.errors.raising?.value
        #expect(window.error?.title == "One")

        // The first is dismissed under another transfer's sheet, which the second waits for in turn.
        window.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips")
        window.error = nil
        window.coverClosed()
        await window.errors.raising?.value
        #expect(window.error == nil)
        window.folderTransfer = nil
        await window.errors.raising?.value
        #expect(window.error?.title == "Two")
        await window.deactivate()
    }

    /// The window's alerts, each dismissed for the next.
    private static func alerts(of window: WorkspaceWindowModel) async -> [WorkspaceError] {
        var alerts: [WorkspaceError] = []
        while let error = window.error {
            alerts.append(error)
            window.error = nil
            window.coverClosed()
            await window.errors.raising?.value
        }
        return alerts
    }
}
