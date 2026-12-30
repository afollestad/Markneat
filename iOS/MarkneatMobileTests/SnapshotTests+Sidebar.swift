import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func changingTheTagFiltersScrollsTheListToTheTop() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let services = mobile.services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        let tagged = Data("---\ntags: [garden]\n---\n\n# Note\n".utf8)
        for index in 1...40 {
            try tagged.write(to: root.appendingPathComponent(String(format: "Note %02d.md", index)))
        }
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services, editor: mobile.editor)
        await model.activate()?.value
        let index = try #require(model.tagIndex)
        try await waitUntil { index.isComplete && !index.catalog.isEmpty }

        // Shown, never key (`iOS/AGENTS.md`).
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        let list = { window.descendants(UICollectionView.self).first { $0.contentSize.height > $0.bounds.height * 2 } }
        let scrollDown = {
            try await self.poll { list() != nil }
            list()?.setContentOffset(CGPoint(x: 0, y: 400), animated: false)
        }
        // The filter chips' bar changes the inset.
        let isAtTop = { list().map { abs($0.contentOffset.y + $0.adjustedContentInset.top) < 0.5 } ?? false }

        try await scrollDown()
        model.setFiltering(true, by: "garden")
        try await poll(isAtTop)

        try await scrollDown()
        model.clearTagFilters()
        try await poll(isAtTop)

        // Under the Pinned header, not just its first row.
        model.setPinned(true, "Note 40.md")
        try await scrollDown()
        model.setFiltering(true, by: "garden")
        try await poll(isAtTop)
        await model.deactivate()
    }

    /// New Folder's row shows with its name open for typing, though it comes in past the bottom of the screen.
    @Test(arguments: [false, true])
    func newFolderInALongListShowsItsNameField(isFiltering: Bool) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        for index in 1...60 {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Folder \(index)"), withIntermediateDirectories: true)
        }
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value

        // Shown, never key (`iOS/AGENTS.md`).
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        try await poll { window.descendants(UICollectionView.self).contains { $0.contentSize.height > $0.bounds.height * 2 } }
        if isFiltering {
            model.setFiltering(true, by: "garden")
            try await poll { !window.descendants(UICollectionView.self).contains { $0.contentSize.height > $0.bounds.height * 2 } }
        }

        await model.newFolder(in: "")
        try await poll {
            window.descendants(UITextField.self).contains { field in
                field.text == "untitled folder" && window.bounds.contains(field.convert(field.bounds, to: window))
            }
        }
        await model.deactivate()
    }

    @Test func workspacePinnedFiles() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let services = mobile.services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects/Garden"), withIntermediateDirectories: true)
        for file in ["Ideas.md", "Reading List.md", "Projects/Garden/Plan.md"] {
            try Data("# \(file)\n\nWhat \(file) is about.\n".utf8).write(to: root.appendingPathComponent(file))
        }
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services, editor: mobile.editor)
        await model.activate()?.value
        await model.load("Projects")
        await model.load("Projects/Garden")
        model.setPinned(true, "Reading List.md")
        model.setPinned(true, "Projects/Garden/Plan.md")
        let summaries = (model.pinnedFiles() + model.children(of: "")).compactMap(model.summary(for:))
        let watches = summaries.map { summary in Task { await model.watch(summary) } }
        defer { watches.forEach { $0.cancel() } }
        try await waitUntil { summaries.allSatisfy { $0.state != .pending && $0.state != .loading } }

        try assertMobileSnapshot(WorkspaceScreen(model: model))
        await model.deactivate()
    }

    @Test func theTagPickersListShowsItsSwitchesWhole() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        try Data("---\ntags: [garden]\n---\n\n# Note\n".utf8).write(to: root.appendingPathComponent("Note.md"))
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let index = try #require(model.tagIndex)
        try await waitUntil { index.isComplete && !index.catalog.isEmpty }

        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: SidebarTagPicker(model: model))
        try await poll { window.first(UISwitch.self) != nil }
        window.layoutIfNeeded()
        let list = try #require(window.first(UIScrollView.self))
        let toggle = try #require(list.first(UISwitch.self))
        let drawn = toggle.convert(toggle.bounds, to: list)
        #expect(list.bounds.contains(drawn), "\(drawn) in \(list.bounds)")
        await model.deactivate()
    }

    /// `waitUntil` for UIKit state, which no observation reports.
    func poll(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline, sourceLocation: sourceLocation)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

extension UIView {
    fileprivate func descendants<V: UIView>(_ type: V.Type) -> [V] {
        subviews.flatMap { subview in [subview as? V].compactMap(\.self) + subview.descendants(type) }
    }
}
