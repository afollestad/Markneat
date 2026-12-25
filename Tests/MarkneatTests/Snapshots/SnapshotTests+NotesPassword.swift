import AppKit
import MarkneatKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatAppCore
@testable import MarkneatUI

/// The notes password's sheets, gate and settings, and a locked note's row.
extension SnapshotTests {
    @Test
    @MainActor
    func lockedNoteGateAndRow() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = try #require(app.services.workspaces.directory(for: .notes))
        let url = notes.appendingPathComponent("Secret.md")
        try Data("Text\n".utf8).write(to: url)
        try await app.services.notes.setPassword("one", hint: nil)
        try await app.services.notes.lock(url, in: notes)
        await app.services.notes.relock()
        let window = await app.window(.internal(.notes))
        await window.open("Secret.md")
        try await waitUntil { window.document?.session?.isShut == true }
        await window.readSummaries()

        assertBothAppearances(DocumentPane(model: window), size: CGSize(width: 480, height: 320))
        assertBothAppearances(SidebarView(model: window), size: CGSize(width: 260, height: 200), testName: "lockedNoteRow")
        await window.deactivate()
    }

    @Test
    @MainActor
    func unlockSheet() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        try await app.services.notes.setPassword("one", hint: "a number")
        await app.services.notes.relock()
        let request = NotesUnlockRequest(
            note: URL(fileURLWithPath: "/Notes/Secret.md"),
            reason: "Unlock this note so its images and links go with it.",
            skip: "Move Without Them"
        )

        assertBothAppearances(NotesUnlockSheet(request: request, model: window), size: CGSize(width: 400, height: 230))
    }

    @Test
    @MainActor
    func unlockSheetOffersTouchID() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let window = WorkspaceWindowModel(workspace: .internal(.notes), services: app.services, editor: app.editor)
        try await app.services.notes.setPassword("one", hint: nil)
        await app.services.notes.keychain.removeAll()
        await app.services.notes.relock()
        await app.services.notes.keep([])
        let request = NotesUnlockRequest(note: URL(fileURLWithPath: "/Notes/Secret.md"), reason: "Unlock this note to remove its lock.")

        assertBothAppearances(NotesUnlockSheet(request: request, model: window), size: CGSize(width: 400, height: 210))
    }

    @Test
    @MainActor
    func notesPasswordSheets() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let notes = app.services.notes
        let form = NotesPasswordModel(.set, notes: notes)
        form.password = "one"
        form.confirmation = "two"
        #expect(await !form.save(reason: ""))

        assertBothAppearances(NotesPasswordSheet(form: form), size: CGSize(width: 400, height: 410), testName: "setNotesPasswordSheet")
        try await notes.setPassword("one", hint: "a number")
        let change = NotesPasswordSheet(form: NotesPasswordModel(.change, notes: notes))
        assertBothAppearances(change, size: CGSize(width: 400, height: 310), testName: "changeNotesPasswordSheet")
        let reset = NotesPasswordSheet(form: NotesPasswordModel(.reset, notes: notes))
        assertBothAppearances(reset, size: CGSize(width: 400, height: 330), testName: "resetNotesPasswordSheet")
    }

    @Test
    @MainActor
    func aWeakPasswordIsWarnedOfOnlyOnceTyped() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let form = NotesPasswordModel(.set, notes: app.services.notes)
        let sheet = NSHostingView(rootView: NotesPasswordSheet(form: form))
        let host = NSWindow(contentRect: CGRect(x: -3000, y: -3000, width: 400, height: 500), styleMask: .titled, backing: .buffered, defer: false)
        host.isReleasedWhenClosed = false
        host.contentView = sheet
        defer { host.close() }
        let password = try #require(await Self.settled(host) { _ in Self.typing(in: host) })
        let repeated = try #require(Self.secureFields(in: sheet).first { $0 != password })
        let height = sheet.fittingSize.height
        host.makeFirstResponder(repeated)
        #expect(await Self.settled(host) { _ in Self.typing(in: host) == repeated ? true : nil } == true)
        host.makeFirstResponder(password)
        form.password = "sunshine"
        #expect(await Self.settled(host) { _ in password.stringValue == "sunshine" ? true : nil } == true)
        #expect(sheet.fittingSize.height == height)

        form.confirmation = "sun"
        #expect(await Self.settled(host) { _ in sheet.fittingSize.height > height ? true : nil } == true)
        form.confirmation = ""
        #expect(await Self.settled(host) { _ in sheet.fittingSize.height == height ? true : nil } == true)

        host.makeFirstResponder(repeated)
        #expect(await Self.settled(host) { _ in sheet.fittingSize.height > height ? true : nil } == true)
        host.makeFirstResponder(password)
        form.password = "sunshin"
        #expect(await Self.settled(host) { _ in password.stringValue == "sunshin" ? true : nil } == true)
        #expect(sheet.fittingSize.height > height)
    }

    private static func typing(in host: NSWindow) -> NSSecureTextField? {
        (host.firstResponder as? NSTextView)?.delegate as? NSSecureTextField
    }

    private static func secureFields(in view: NSView) -> [NSSecureTextField] {
        (view as? NSSecureTextField).map { [$0] } ?? view.subviews.flatMap(secureFields(in:))
    }

    @Test
    @MainActor
    func settingsNotesPassword() async throws {
        let app = TestApp()
        defer { app.cleanUp() }
        let model = SettingsModel(services: app.services)
        model.page = .notesPassword
        try await app.services.notes.setPassword("one", hint: nil)
        assertBothAppearances(SettingsDetail(model: model, mac: app.mac), size: CGSize(width: Self.settingsDetailWidth, height: 420))
    }
}
