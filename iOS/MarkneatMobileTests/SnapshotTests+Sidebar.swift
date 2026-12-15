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
        let services = MobileServices(profile: profile, summarizer: UnavailableSummarizer()).services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        // Each list's first row, the folder and the note in it, is missing from the other.
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Archive"), withIntermediateDirectories: true)
        let tagged = Data("---\ntags: [garden]\n---\n\n# Note\n".utf8)
        try tagged.write(to: root.appendingPathComponent("Archive/Alpha.md"))
        for index in 1...40 {
            try tagged.write(to: root.appendingPathComponent(String(format: "Note %02d.md", index)))
        }
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services)
        await model.activate()?.value
        let index = try #require(model.tagIndex)
        try await waitUntil { index.isComplete && !index.catalog.isEmpty }

        // Shown, never key (`iOS/AGENTS.md`).
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.isHidden = false
        defer { window.isHidden = true }
        var found: UICollectionView?
        try await poll {
            found = window.descendants(UICollectionView.self).first { $0.contentSize.height > $0.bounds.height * 2 }
            return found != nil
        }
        let list = try #require(found)
        // The filter chips' bar changes the inset.
        let isAtTop = { abs(list.contentOffset.y + list.adjustedContentInset.top) < 0.5 }

        list.setContentOffset(CGPoint(x: 0, y: 400), animated: false)
        model.setFiltering(true, by: "garden")
        #expect(model.filteredFiles().first?.relativePath == "Archive/Alpha.md")
        try await poll(isAtTop)

        // Expanded, so the scroll back must find a folder whose element holds its contents' rows too.
        model.setExpanded(true, folder: "Archive")
        await model.load("Archive")
        list.setContentOffset(CGPoint(x: 0, y: 400), animated: false)
        model.clearTagFilters()
        try await poll(isAtTop)
        await model.deactivate()
    }

    /// `waitUntil` for UIKit state, which no observation reports.
    private func poll(sourceLocation: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async throws {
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
