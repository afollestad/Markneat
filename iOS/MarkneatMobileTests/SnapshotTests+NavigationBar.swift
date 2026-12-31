import MarkneatAppCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test(arguments: [true, false])
    func aNoteOpenedAsAnAlertOpensOrClosesKeepsItsTitle(closing: Bool) async throws {
        // An iPad's split isn't collapsed.
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        for name in ["Plain.md", "Welcome.md"] {
            try Data("Text\n".utf8).write(to: root.appendingPathComponent(name))
        }
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let system = try #require(mobile.editor.system as? MobileSystem)
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        try await poll { model.rowsOnScreen["Welcome.md"] == 1 }
        let bar = try #require(window.first(UINavigationBar.self))
        let navigation = try #require(bar.delegate as? UINavigationController)
        func open(_ note: String) async throws {
            model.select(note)
            try await poll {
                navigation.viewControllers.count == 2 && navigation.transitionCoordinator == nil
                    && model.document?.session?.phase == .ready
            }
            await system.nextCommit(in: window)
        }

        try await open("Plain.md")
        let height = bar.frame.height
        #expect(bar.topItem?.title == "Plain.md")
        navigation.popViewController(animated: false)
        try await poll { model.selectedNote == nil && navigation.viewControllers.count == 1 }

        let alert = UIAlertController(title: "Alert", message: nil, preferredStyle: .alert)
        navigation.present(alert, animated: !closing)
        if closing {
            await MobileSystem.transitionsEnd(in: window)
            alert.dismiss(animated: true)
        }
        // `open` selects in this same turn, before the alert can finish.
        try #require(MobileSystem.topController(in: window)?.transitionCoordinator != nil)
        try await open("Welcome.md")
        #expect(bar.topItem?.title == "Welcome.md")
        #expect(bar.frame.height == height)

        await model.deactivate()
    }

    /// Several launches, as SwiftUI lost the selection in about one of six.
    @Test func aNoteReopenedAtLaunchCountsAsShown() async throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        try Data("Text\n".utf8).write(to: root.appendingPathComponent("Welcome.md"))
        mobile.services.workspaceState.update(.internal(.notes)) { $0.selectedFile = "Welcome.md" }

        for launch in 1...15 {
            let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
            let window = try shownWindow()
            window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
            try await poll {
                let navigation = window.first(UINavigationBar.self)?.delegate as? UINavigationController
                return navigation?.viewControllers.count == 2 && navigation?.transitionCoordinator == nil
                    && model.document?.session?.phase == .ready
            }
            #expect(!model.hidesEditor, "Launch \(launch)")
            window.isHidden = true
            window.rootViewController = nil
            await model.deactivate()
        }
    }

    @Test func aNotesBarNeverMinimizes() async throws {
        // The iPhone's tests run on iOS 27.0.
        guard #available(iOS 27.1, *) else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let root = try #require(mobile.services.workspaces.directory(for: .notes))
        try Data("Text\n".utf8).write(to: root.appendingPathComponent("Plain.md"))
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        await model.activate()?.value
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        model.select("Plain.md")

        var bar: UINavigationBar?
        try await poll {
            bar = window.first(UINavigationBar.self) { $0.topItem?.title == "Plain.md" }
            return bar != nil && model.document?.session?.phase == .ready
        }
        #expect(bar?.topItem?.navigationBarMinimization.minimizationBehavior == .never)

        await model.deactivate()
    }
}
