import Foundation
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

/// Files that links lead to, and a file opened alone.
extension SnapshotTests {
    /// Over the note, whose screen would close it as it left the window.
    @Test func aLinkedFileShowsInAPreview() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }
        let file = try #require(model.document?.session?.url.deletingLastPathComponent().appendingPathComponent("Plan.txt"))
        try Data("Plan".utf8).write(to: file)

        model.document?.renderedEditor.onOpenLink?("Plan.txt")
        try await poll { MobileSystem.topController(in: window) is FilePreview }
        let preview = try #require(MobileSystem.topController(in: window) as? FilePreview)
        try await poll { preview.viewIfLoaded?.window != nil && preview.transitionCoordinator == nil }
        #expect(preview.currentPreviewItem?.previewItemURL?.lastPathComponent == "Plan.txt")
        #expect(window.rootViewController?.viewIfLoaded?.window != nil)
        #expect(model.document != nil)
        preview.dismiss(animated: false)
        await model.deactivate()
    }

    @Test(arguments: [false, true])
    func aFileOpenedAloneHidesTheSidebarAndTakesNoImagesOrSketches(inSource: Bool) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("One\n", to: "Lone.md")
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let window = try shownWindow()
        defer { window.isHidden = true }

        // The same file in its folder, which takes both.
        for workspace in [WorkspaceRef.folder(at: folder.url), .file(at: file)] {
            mobile.services.router.show(workspace, selecting: "Lone.md")
            let model = WorkspaceWindowModel(workspace: workspace, services: mobile.services, editor: mobile.editor)
            await model.activate()?.value
            if inSource != model.showsSource {
                await model.toggleSource()
            }
            window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
            if window.traitCollection.horizontalSizeClass == .regular {
                var split: UISplitViewController? { window.rootViewController?.children.lazy.compactMap { $0 as? UISplitViewController }.first }
                try await poll { split != nil }
                #expect((split?.displayMode == .secondaryOnly) == model.isFileAlone)
            }
            let document = try #require(model.document)
            var directory: URL?? {
                inSource ? document.editor.shownHost.map(\.imageDirectory) : document.renderedEditor.engine.map(\.imageDirectory)
            }
            try await poll { directory != nil }
            #expect((directory == .some(nil)) == model.isFileAlone)

            // For the keyboard bar's Insert menu.
            window.makeKey()
            if inSource {
                document.editor.focus()
            } else {
                document.renderedEditor.focus()
            }
            try await poll { model.takes(.insertTable) }
            #expect(model.takes(.insertImage) == !model.isFileAlone)
            #expect(model.takes(.insertSketch) == !model.isFileAlone)
            await model.deactivate()
        }
    }

    /// The read ends, or is cancelled, while the wait is still coming up.
    @Test(arguments: [false, true])
    func aLinkedFileStillDownloadingShowsAWait(cancels: Bool) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }
        let file = try #require(model.document?.session?.url.deletingLastPathComponent().appendingPathComponent("Plan.txt"))
        try Data("Plan".utf8).write(to: file)
        let hold = HeldReads(of: file)
        defer { hold.stop() }

        var hasEnded = false
        Task {
            await model.editor.system.openFile(file, in: window)
            hasEnded = true
        }
        try await poll { MobileSystem.topController(in: window) is UIHostingController<WaitSheet> }
        let wait = try #require(MobileSystem.topController(in: window) as? UIHostingController<WaitSheet>)
        if cancels {
            wait.rootView.cancel()
        } else {
            // Not `letGo()`, which would hold Quick Look's own reads.
            hold.stop()
        }
        // A notice would keep it from ending.
        try await poll { hasEnded }
        if !cancels {
            // Quick Look comes up once it has loaded.
            try await poll { MobileSystem.topController(in: window) is FilePreview }
            let preview = try #require(MobileSystem.topController(in: window) as? FilePreview)
            #expect(preview.presentingViewController !== wait)
            try await poll { preview.viewIfLoaded?.window != nil && preview.transitionCoordinator == nil }
            preview.dismiss(animated: false)
        }
        try await poll { window.rootViewController?.presentedViewController == nil }
        await model.deactivate()
    }

    @Test(arguments: ["Gone.pdf", "Folder", "Data.unknownkind"])
    func aLinkedFileWithNoPreviewSaysSo(_ name: String) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let (model, window) = try await shownNote(in: profile)
        defer { window.isHidden = true }
        let folder = try #require(model.document?.session?.url.deletingLastPathComponent())
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Folder"), withIntermediateDirectories: false)
        try Data([0, 1, 2]).write(to: folder.appendingPathComponent("Data.unknownkind"))

        model.document?.renderedEditor.onOpenLink?(name)
        try await readNotice("Couldn't Open “\(name)”", in: window)
        await model.deactivate()
    }
}
