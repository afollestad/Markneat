import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

/// Where the window's questions show (`WorkspaceConfirmation.anchor`).
extension SnapshotTests {
    @Test func aRowsQuestionPointsAtTheRow() async throws {
        let plain = try await pointedAtInSidebar(by: .moveToTrash("Plain.md"))
        #expect(!plain.isEmpty && plain.height < 100, "Points at \(plain)")
        #expect(try await pointedAtInSidebar(by: .lockNote("Plain.md", readableImages: 0, fromRow: true)) == plain)
        let welcome = try await pointedAtInSidebar(by: .lockNote("Welcome.md", readableImages: 0, fromRow: true))
        #expect(!welcome.isEmpty && !welcome.intersects(plain), "Points at \(welcome), with the other row at \(plain)")
    }

    @Test func anErrorBehindAnAlertShowsOnceItCloses() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        try await poll { model.hostWindow === window }
        let titles = ["One", "Two", "Three"]
        titles.forEach { model.show(WorkspaceError($0, message: "")) }

        for title in titles {
            try await poll { (MobileSystem.topController(in: window) as? UIAlertController)?.title == title }
            await MobileSystem.transitionsEnd(in: window)
            model.error = nil
        }
        try await poll { window.rootViewController?.presentedViewController == nil }
        await model.deactivate()
    }

    /// Its error is said as its progress sheet closes.
    @Test func anExportThatFailsAtOnceSaysWhy() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        let closed = root.appendingPathComponent("Closed.md")
        try Data("Text\n".utf8).write(to: closed)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: closed.path)
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        try await poll { model.hostWindow === window }

        await model.exportWorkspace()
        try await poll { (MobileSystem.topController(in: window) as? UIAlertController)?.message?.contains("“Closed.md”") == true }
        await MobileSystem.transitionsEnd(in: window)
        model.error = nil
        try await poll { window.rootViewController?.presentedViewController == nil }
        await model.deactivate()
    }

    /// Its error is said before its progress sheet closes.
    @Test func aMoveThatFailsAsItsProgressShowsSaysWhy() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        try await poll { model.hostWindow === window }
        model.folderTransfer = FolderTransferProgress(direction: .moving, name: "Trips")
        try await poll { window.rootViewController?.presentedViewController != nil }

        model.show(WorkspaceError("Failed", message: ""))
        model.folderTransfer = nil
        try await poll { (MobileSystem.topController(in: window) as? UIAlertController)?.title == "Failed" }
        await MobileSystem.transitionsEnd(in: window)
        model.error = nil
        try await poll { window.rootViewController?.presentedViewController == nil }
        await model.deactivate()
    }

    @Test func aLockQuestionIsAnAlertOnceItsRowHasScrolledAway() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        for number in 100..<200 {
            try Data("Text\n".utf8).write(to: root.appendingPathComponent("\(number).md"))
        }
        try await mobile.services.notes.setPassword("one", hint: nil)
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        var asked: UIAlertController? {
            MobileSystem.topController(in: window) as? UIAlertController
        }
        try await poll { model.rowsOnScreen["100.md"] == 1 }

        await model.changeLock(of: "100.md", fromRow: true)
        try await poll { asked != nil }
        #expect(asked?.preferredStyle == .actionSheet)
        model.cancelConfirmation()
        try await poll { asked == nil }

        let list = try #require(window.first(UICollectionView.self) { $0.contentSize.height > $0.bounds.height * 2 })
        let top = list.contentOffset
        list.setContentOffset(CGPoint(x: 0, y: list.contentSize.height - list.bounds.height), animated: false)
        try await poll { model.rowsOnScreen["100.md"] == 0 }
        await model.changeLock(of: "100.md", fromRow: true)
        try await poll { asked != nil }
        #expect(asked?.preferredStyle == .alert)
        model.cancelConfirmation()
        try await poll { asked == nil }

        list.setContentOffset(top, animated: false)
        try await poll { model.rowsOnScreen["100.md"] == 1 }
        await model.deactivate()
    }

    @Test func deletingAWorkspacePointsAtItsMenu() async throws {
        let source = try await pointedAtInSidebar(by: .deleteICloudWorkspace(.notes))
        #expect(!source.isEmpty && source.height < 100, "Points at \(source)")
    }

    @Test func sharingALockedNotePointsAtTheShareButton() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)

        let source = try await pointedAt(by: .shareLockedNote("Secret.md"), in: model)
        #expect(!source.isEmpty && source.height < 100, "Points at \(source)")
        await model.deactivate()
    }

    @Test(arguments: [
        WorkspaceConfirmation.openLink(URL(filePath: "/link")),
        .discardUnsavedEdits(file: "Secret.md", then: nil, trashing: nil),
        .lockNote("Secret.md", readableImages: 0),
        .undoForGood("Copy", registered: 1),
        .resumeSketch("Secret.md")
    ])
    func aQuestionWithNothingToPointAtIsAnAlert(_ question: WorkspaceConfirmation) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)

        try await ask(question, in: model) { asked, _ in
            #expect(asked.preferredStyle == .alert)
        }
        await model.deactivate()
    }

    /// What `question`'s popover points at beside `Plain.md` and `Welcome.md`, neither open. Each question gets its own
    /// model: a hidden window's screen deactivates its model late, which would list the files again under the next one.
    private func pointedAtInSidebar(by question: WorkspaceConfirmation) async throws -> CGRect {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        for name in ["Plain.md", "Welcome.md"] {
            try Data("Text\n".utf8).write(to: root.appendingPathComponent(name))
        }
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let source = try await pointedAt(by: question, in: model)
        await model.deactivate()
        return source
    }

    /// What `question`'s popover points at, in its window.
    private func pointedAt(by question: WorkspaceConfirmation, in model: WorkspaceWindowModel) async throws -> CGRect {
        try await ask(question, in: model) { asked, window in
            let popover = try #require(asked.popoverPresentationController)
            // SwiftUI gives it a bar's button as an item, and any other view with a rect.
            if let view = popover.sourceView {
                return view.convert(popover.sourceRect.isNull ? view.bounds : popover.sourceRect, to: window)
            }
            return try #require(popover.sourceItem).frame(in: window) ?? .null
        }
    }

    /// Reads `question` as asked in a window of its own.
    private func ask<Answer>(
        _ question: WorkspaceConfirmation, in model: WorkspaceWindowModel, _ read: (UIAlertController, UIWindow) throws -> Answer
    ) async throws -> Answer {
        let window = try shownWindow()
        defer {
            model.confirmation = nil
            window.isHidden = true
        }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        model.confirmation = question
        try await poll { MobileSystem.topController(in: window) is UIAlertController }
        return try read(try #require(MobileSystem.topController(in: window) as? UIAlertController), window)
    }
}
