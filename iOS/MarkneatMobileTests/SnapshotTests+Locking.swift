import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func lockedNoteGate() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)
        await model.services.notes.relock()
        #expect(model.document?.session?.isShut == true)

        try assertMobileSnapshot(WorkspaceScreen(model: model))
        await model.deactivate()
    }

    @Test func notesPasswordSettings() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services
        try await services.notes.setPassword("one", hint: nil)

        try assertMobileSnapshot(NavigationStack { SettingsPageScreen(page: .notesPassword, model: services.settingsWindow) })
    }

    @Test func notesPasswordSettingsAtTheLargestTextSize() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let services = MobileServices(profile: profile).services
        try await services.notes.setPassword("one", hint: nil)
        // The menu is the page's last row, below an iPhone's first screenful.
        let screen = SettingsPageScreen(page: .notesPassword, model: services.settingsWindow).defaultScrollAnchor(.bottom)

        try assertMobileSnapshot(NavigationStack { screen }, contentSize: .accessibilityExtraExtraExtraLarge)
    }

    @Test func anUnlockedNoteIsCoveredWhileItsSceneIsntActive() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        let cover = NotesCover()
        cover.follow(window) { model.showsUnlockedNote }
        let center = NotificationCenter.default

        center.post(name: UIScene.willDeactivateNotification, object: scene)
        #expect(window.subviews.count == 1)
        center.post(name: UIScene.didActivateNotification, object: scene)
        #expect(window.subviews.isEmpty)

        // Behind its gate, or behind an iPhone's file list, there's nothing to cover.
        model.hidesEditor = true
        center.post(name: UIScene.willDeactivateNotification, object: scene)
        #expect(window.subviews.isEmpty)
        model.hidesEditor = false
        await model.services.notes.relock()
        center.post(name: UIScene.willDeactivateNotification, object: scene)
        #expect(window.subviews.isEmpty)
        await model.deactivate()
    }

    /// Only a key window shows the hang it guards against.
    @Test(arguments: [false, true])
    func aNoteStopsTakingEditsWhileTyping(showsSource: Bool) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)
        model.showsSource = showsSource
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var text: UIView?
        func typing() -> Bool {
            text = showsSource ? window.first(SourceTextView.self) : window.first(BlockListCanvasUIView.self)
            return text?.becomeFirstResponder() == true
        }
        func takesEdits() -> Bool? {
            (text as? SourceTextView)?.isEditable ?? (text as? BlockListCanvasUIView)?.isEditable
        }
        try await poll { typing() }
        let writingTools = (text as? SourceTextView)?.writingToolsBehavior ?? (text as? BlockListCanvasUIView)?.writingToolsBehavior
        #expect(writingTools == UIWritingToolsBehavior.none)
        #expect((window.gestureRecognizers ?? []).count { $0 is NotesActivity } == 1)
        let content = window.subviews.count
        NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: window.windowScene)
        #expect(window.subviews.count == content + 1)
        NotificationCenter.default.post(name: UIScene.didActivateNotification, object: window.windowScene)
        #expect(window.subviews.count == content)

        model.document?.session?.lock(.detached)
        try await poll { takesEdits() == false && text?.isFirstResponder == false }
        // A read-only note takes the keyboard to select in.
        try await poll { typing() }
        model.document?.session?.lock(nil)
        try await poll { takesEdits() == true }
        try await poll { typing() }
        await model.services.notes.relock()
        try await poll { text?.window == nil && text?.isFirstResponder == false }
        await model.deactivate()
    }

    @Test func aNoteStopsTakingEditsWhileTypingATag() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await poll { window.first(BlockListUIView.self)?.engine.isEditable == true }
        let list = try #require(window.first(BlockListUIView.self))
        list.engine.beginAddingFrontMatterTag()
        try await poll { list.engine.frontMatterHeaderHasKeyboard }

        model.document?.session?.lock(.detached)
        try await poll { !list.engine.isEditable && !list.engine.frontMatterHeaderHasKeyboard }
        await model.deactivate()
    }

    @Test func aWindowsPrintEndsOnlyForItsOwnRelock() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        defer { window.isHidden = true }
        let other = UIWindow(windowScene: scene)
        let system = MobileSystem()
        let pages = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { $0.beginPage() }
        let print = Task { await system.printPDF(pages, title: "Note", in: window) }
        try await poll { system.printPanel != nil }

        system.endPrint(in: other)
        #expect(system.printPanel?.isEnded == false)
        system.endPrint(in: window)
        #expect(await print.value == false)
        #expect(system.printPanel == nil)
        #expect(window.rootViewController?.presentedViewController == nil)

        // Up, it goes too, and what printed hears of it.
        let shown = Task { await system.printPDF(pages, title: "Note", in: window) }
        try await poll { window.rootViewController?.presentedViewController != nil }
        system.endPrint(in: window)
        #expect(await shown.value == false)
        try await poll { window.rootViewController?.presentedViewController == nil }
    }

    @Test func aWindowCountsActivityForTheNotesItShowsLast() throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        var counts = [0, 0]
        NotesActivity.follow(in: window) { counts[0] += 1 }
        NotesActivity.follow(in: window) { counts[1] += 1 }

        let followers = (window.gestureRecognizers ?? []).filter { $0 is NotesActivity }
        #expect(followers.map { $0.shouldReceive(UIEvent()) } == [false])
        #expect(counts == [0, 1])
        #expect((followers.first as? UIPanGestureRecognizer)?.allowedScrollTypesMask == .all)
        let canvas = BlockListUIView(theme: EditorTheme(textSize: 15))
        window.addSubview(canvas)
        _ = canvas.canvas.accessibilityPageContent()
        #expect(counts == [0, 2])
        _ = canvas.canvas.accessibilityContent(forLineNumber: 0)
        #expect(counts == [0, 3])
        NotificationCenter.default.post(name: UIAccessibility.elementFocusedNotification, object: nil)
        #expect(counts == [0, 4])
    }

    @Test func theRestCountsAsReadUntilVoiceOverLeavesTheNote() async throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        let view = BlockListUIView(theme: EditorTheme(textSize: 15))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.engine.setDocument(MarkdownParser.parse(SourceBuffer(Array(repeating: "Words in one paragraph.", count: 200).joined(separator: "\n\n"))))
        window.addSubview(view)
        view.layoutIfNeeded()
        let canvas = view.canvas
        var pauses = 0
        canvas.voiceOver.isRunning = { true }
        canvas.voiceOver.pause = {
            // The first page's count, cancelled by the next one's, still gets here.
            try Task.checkCancellation()
            pauses += 1
            // Past a screenful's.
            if pauses == 50 {
                canvas.accessibilityElementDidLoseFocus()
            }
            try Task.checkCancellation()
        }
        _ = canvas.accessibilityPageContent()
        #expect(canvas.reading != nil)
        canvas.accessibilityElementDidBecomeFocused()
        #expect(canvas.accessibilityScroll(.next))
        _ = canvas.accessibilityPageContent()
        var counts = 0
        NotesActivity.follow(in: window) { counts += 1 }

        await canvas.reading?.value

        #expect(pauses == 50)
        #expect(counts == 49)
    }

    /// The model of a window showing a locked note, unlocked.
    func openLockedNote(
        in profile: AppStorageProfile, text: String = "---\ntags: [beach]\n---\n\n# Secret\n", system: MobileSystem = MobileSystem()
    ) async throws -> WorkspaceWindowModel {
        let mobile = MobileServices(profile: profile, system: system, summarizer: UnavailableSummarizer())
        let services = mobile.services
        let root = try #require(services.workspaces.directory(for: services.workspaces.lastUsedID))
        let note = root.appendingPathComponent("Secret.md")
        try Data(text.utf8).write(to: note)
        try await services.notes.setPassword("one", hint: nil)
        _ = try await services.notes.lock(note, in: root)
        let model = WorkspaceWindowModel(workspace: .internal(services.workspaces.lastUsedID), services: services, editor: mobile.editor)
        await model.activate()?.value
        model.select("Secret.md")
        try await waitUntil { model.document?.session?.phase == .ready }
        #expect(model.showsUnlockedNote)
        return model
    }
}

extension UIView {
    func first<V: UIView>(_ type: V.Type, where matches: (V) -> Bool = { _ in true }) -> V? {
        if let view = self as? V, matches(view) {
            return view
        }
        for view in subviews {
            if let found = view.first(type, where: matches) {
                return found
            }
        }
        return nil
    }
}
