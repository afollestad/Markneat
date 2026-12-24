import MarkneatAppCore
import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func sourceFocusWaitsForTheWindow() async throws {
        let window = try shownWindow()
        defer { window.isHidden = true }
        let controller = SourceEditorController()
        let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
        controller.host = view
        controller.focus()

        window.rootViewController?.view.addSubview(view)
        try await waitUntil { view.isFirstResponder }
    }

    @Test func aReadOnlySourceViewHoldsTheKeyboardWithoutTyping() throws {
        let window = try shownWindow()
        defer { window.isHidden = true }
        let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
        window.rootViewController?.view.addSubview(view)
        view.isEditable = false
        #expect(view.becomeFirstResponder())
        #expect(!window.keyboardTakesTyping)
        view.isEditable = true
        #expect(view.becomeFirstResponder())
        #expect(window.keyboardTakesTyping)
    }

    @Test(arguments: [0, 0.2, 0.5, 0.9], [false, true])
    func aNoteLockedAndUnlockedComesBackWhereItWas(at place: Double, inANewView: Bool) async throws {
        let window = try shownWindow()
        defer { window.isHidden = true }
        let controller = SourceEditorController()
        let frame = CGRect(x: 0, y: 0, width: 390, height: 600)
        func newView() -> SourceTextView {
            let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
            // As SwiftUI does: the text, the window, then the size.
            controller.host = view
            window.rootViewController?.view.addSubview(view)
            view.frame = frame
            view.layoutIfNeeded()
            return view
        }
        let long = String(repeating: "words that wrap ", count: 20)
        let text = (0..<800).map { "Line \($0) \($0.isMultiple(of: 3) ? long : "")\n" }.joined()
        controller.load(text)
        var view = newView()
        controller.load(text)
        let top = view.contentOffset.y
        view.layoutManager.ensureLayout(for: view.textContainer)
        view.layoutIfNeeded()
        if place > 0 {
            view.contentOffset.y = view.contentSize.height * place
            view.layoutIfNeeded()
        }
        let shown = try #require(view.shownCharacters())
        #expect(place == 0 || shown.location > 1000)

        for _ in 0..<3 {
            controller.letGo()
            #expect(view.string.isEmpty)
            if inANewView {
                view.removeFromSuperview()
                controller.detach(view)
            }
            controller.load(text)
            if inANewView {
                view = newView()
            }
            view.layoutIfNeeded()
        }
        let back = try #require(view.shownCharacters())
        #expect(abs(back.location - shown.location) < 60, "Within a line")
        #expect(place > 0 || view.contentOffset.y <= 0)

        controller.load(text)
        #expect(view.contentOffset.y == top, "A later load starts at the top")
    }

    @Test func anotherSizeClassKeepsTheSourcesPlaceAndWhatIsTyped() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile)
        model.showsSource = true
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let editor = try #require(model.document?.editor)
        try await poll { editor.host?.isInWindow == true && !editor.currentText().isEmpty }
        editor.load((0..<800).map { "Line \($0)\n" }.joined())
        var view = try #require(editor.host as? SourceTextView)
        view.layoutManager.ensureLayout(for: view.textContainer)
        view.layoutIfNeeded()
        view.contentOffset.y = 6000
        view.layoutIfNeeded()
        let shown = try #require(view.shownCharacters()).location
        #expect(shown > 1000)

        for step in 0..<4 {
            view = try await screen.resize(compact: step.isMultiple(of: 2), replacing: view)
            #expect(editor.host === view)
            #expect(abs(try #require(view.shownCharacters()).location - shown) < 40, "Within a few lines")
            view.selectSource(NSRange(location: 0, length: 0))
            view.insertText("Typed \(step). ")
            let isHeard = editor.currentText().hasPrefix("Typed \(step). ")
            #expect(isHeard)
        }
        await model.deactivate()
    }

    @Test func anotherSizeClassKeepsTheRenderedNotesPlaceAndWhatIsTyped() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: (0..<300).map { "Paragraph \($0)\n\n" }.joined())
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let editor = try #require(model.document?.renderedEditor)
        try await poll { editor.engine?.host.isInWindow == true && editor.engine?.isEditable == true }
        var view = try #require(screen.views(BlockListUIView.self).first)
        view.engine.scroll(toLeaf: 100)
        view.layoutIfNeeded()
        let shown = try #require(view.engine.topPlace()?.leaf)
        #expect(shown > 50)

        for step in 0..<4 {
            view = try await screen.resize(compact: step.isMultiple(of: 2), replacing: view)
            #expect(editor.engine === view.engine)
            #expect(view.engine.topPlace()?.leaf == shown)
            view.engine.placeCaret(at: DocumentPosition(index: shown + 2, offset: 0))
            view.canvas.insertText("Typed \(step). ")
            editor.finishComposition()
            let text = MarkdownSerializer.serialize(try #require(model.document?.session?.document)).bytes
            let isHeard = String(utf8: text).contains("Typed \(step). ")
            #expect(isHeard)
        }
        await model.deactivate()
    }

    /// SwiftUI makes a source view for the size class it's leaving too, after the one it keeps.
    @Test(arguments: [0, 100, 200])
    func aNoteUnlockedOrSwitchedToSourceAsItsWindowNarrowsTakesTyping(after delay: Int) async throws {
        // Animating a size class crashes an iPhone's split view.
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return
        }
        for isUnlocked in [false, true] {
            let profile = AppStorageProfile.test()
            defer { profile.cleanUp() }
            let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
            model.showsSource = isUnlocked
            let screen = try ResizedScreen(model, in: shownWindow())
            defer { screen.window.isHidden = true }
            let document = try #require(model.document)
            if isUnlocked {
                try await poll { !document.editor.currentText().isEmpty }
                await model.services.notes.relock()
                try await poll { screen.views(SourceTextView.self).isEmpty }
            } else {
                try await poll { document.renderedEditor.engine?.host.isInWindow == true }
            }
            UIView.animate(withDuration: 0.3) {
                screen.size(compact: true)
            }
            try await Task.sleep(for: .milliseconds(delay))
            if isUnlocked {
                #expect(try await model.services.notes.unlock("one") == .opened)
            } else {
                await model.toggleSource()
            }
            // Past the animation, as SwiftUI drops the view it isn't keeping.
            try await Task.sleep(for: .milliseconds(600))
            try await poll { screen.views(SourceTextView.self).map(\.string.isEmpty) == [false] }

            let view = try #require(screen.views(SourceTextView.self).first)
            #expect(document.editor.host === view)
            #expect(view.string == "One\n\nTwo\n")
            view.insertText("Typed. ")
            #expect(document.editor.currentText() == view.string)
            await model.deactivate()
        }
    }

    enum RenderedOpening: CaseIterable {
        case unlocking, leavingSource, anotherNote
    }

    /// As for source views. Checked as soon as one view is left: SwiftUI's next update would hide its missing controller.
    @Test(arguments: RenderedOpening.allCases, [0, 100, 200])
    func aNoteShownRenderedAsItsWindowNarrowsTakesCommands(_ opening: RenderedOpening, after delay: Int) async throws {
        // Animating a size class crashes an iPhone's split view.
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let text = "# One\n\n# Two\n"
        let model = try await openLockedNote(in: profile, text: text)
        try Data(text.utf8).write(to: try #require(model.root).appendingPathComponent("Other.md"))
        model.showsSource = opening == .leavingSource
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let secret = try #require(model.document)
        if opening == .leavingSource {
            try await poll { !secret.editor.currentText().isEmpty }
        } else {
            try await poll { secret.renderedEditor.engine?.host.isInWindow == true }
        }
        if opening == .unlocking {
            await model.services.notes.relock()
            try await poll { screen.views(BlockListUIView.self).isEmpty }
        }
        UIView.animate(withDuration: 0.3) {
            screen.size(compact: true)
        }
        try await Task.sleep(for: .milliseconds(delay))
        switch opening {
        case .unlocking:
            #expect(try await model.services.notes.unlock("one") == .opened)
        case .leavingSource:
            await model.toggleSource()
        case .anotherNote:
            await model.open("Other.md")
        }
        // Past the animation, as SwiftUI drops the view it isn't keeping.
        try await Task.sleep(for: .milliseconds(600))
        try await poll { screen.views(BlockListUIView.self).count == 1 }

        let document = try #require(model.document)
        #expect((document === secret) == (opening != .anotherNote))
        let view = try #require(screen.views(BlockListUIView.self).first)
        #expect(document.renderedEditor.engine === view.engine)
        if opening == .leavingSource {
            try await poll { model.takesRenderedCommands }
        }
        let heading = try #require(document.session?.document?.leaves[1])
        #expect(document.renderedEditor.jump(toBlock: heading.id, near: 1))
        #expect(view.engine.caretPosition() == DocumentPosition(index: 1, offset: 0))
        await model.deactivate()
    }

    /// The new view was made with the note as it was before the tag, whose front matter moves every block along.
    @Test func aTagLandingAtAnotherSizeClassLeavesTheTextTypedNextInItsBlock() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n\nThree\n")
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let editor = try #require(model.document?.renderedEditor)
        try await poll { editor.engine?.host.isInWindow == true && editor.engine?.isEditable == true }
        let old = try #require(screen.views(BlockListUIView.self).first)
        // The tag's field takes the keyboard only in a key window.
        screen.window.makeKey()
        #expect(editor.insert(.tags))
        try await poll { old.engine.frontMatterHeaderHasKeyboard }
        let header = try #require(old.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        try #require(header.editingField as? FrontMatterLineField).insertText("beach")

        let view = try await screen.resize(compact: true, replacing: old)
        #expect(editor.engine === view.engine)
        #expect(view.engine.document?.leaves.count == 4)
        view.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        view.canvas.insertText("X")
        editor.finishComposition()
        let text = String(utf8: MarkdownSerializer.serialize(try #require(model.document?.session?.document)).bytes)
        #expect(text.contains("beach"))
        #expect(text.hasSuffix("One\n\nXTwo\n\nThree\n"))
        await model.deactivate()
    }

    @Test(arguments: [false, true])
    func imagesChosenAtAnotherSizeClassGoWhereTheyWereAskedFor(showsSource: Bool) async throws {
        let chosen = try ChosenShot()
        defer { chosen.cleanUp() }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
        model.showsSource = showsSource
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        if showsSource {
            try await poll { document.editor.host?.isInWindow == true && !document.editor.currentText().isEmpty }
            document.editor.chooseImages = { await chosen.choose() }
            document.editor.select(5)
            let old = try #require(document.editor.host as? SourceTextView)
            old.chooseImagesToInsert()
            try await poll { chosen.isAsked }
            _ = try await screen.resize(compact: true, replacing: old)
        } else {
            try await poll { document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true }
            document.renderedEditor.chooseImages = { await chosen.choose() }
            let old = try #require(screen.views(BlockListUIView.self).first)
            old.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
            old.engine.insertBlock(.image)
            try await poll { chosen.isAsked }
            _ = try await screen.resize(compact: true, replacing: old)
        }
        chosen.answer()

        try await poll {
            (showsSource ? document.editor.currentText() : renderedText(of: document)) == "One\n\n![shot](assets/shot.png)Two\n"
        }
        await model.deactivate()
    }

    @Test func imagesDroppedAsTheSizeClassChangesGoWhereTheyWereDropped() async throws {
        let chosen = try ChosenShot()
        defer { chosen.cleanUp() }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        try await poll { document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true }
        let old = try #require(screen.views(BlockListUIView.self).first)
        let (load, loaded) = AsyncStream.makeStream(of: Void.self)
        let provider = NSItemProvider()
        provider.suggestedName = "shot.png"
        let shot = chosen.shot
        provider.registerFileRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            Task {
                for await _ in load {}
                completion(shot, false, nil)
            }
            return nil
        }
        old.drop(ProvidedImages([provider]), at: Place(DocumentPosition(index: 1, offset: 0)))
        _ = try await screen.resize(compact: true, replacing: old)
        loaded.finish()

        try await poll { renderedText(of: document) == "One\n\n![shot](assets/shot.png)Two\n" }
        await model.deactivate()
    }

    /// SwiftUI can make a view for the size class it's leaving too, after the one it keeps.
    @Test func imagesChosenAfterAnAnimatedSizeClassGoInTheNote() async throws {
        // Animating a size class crashes an iPhone's split view.
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return
        }
        let chosen = try ChosenShot()
        defer { chosen.cleanUp() }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        let editor = document.renderedEditor
        try await poll { editor.engine?.host.isInWindow == true && editor.engine?.isEditable == true }
        editor.chooseImages = { await chosen.choose() }
        let old = try #require(screen.views(BlockListUIView.self).first)
        old.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        old.engine.insertBlock(.image)
        try await poll { chosen.isAsked }
        UIView.animate(withDuration: 0.3) {
            screen.size(compact: true)
        }
        // Past the animation, as SwiftUI drops the view it isn't keeping.
        try await Task.sleep(for: .milliseconds(600))
        try await poll { old.window == nil && screen.views(BlockListUIView.self).count == 1 }
        #expect(editor.engine === screen.views(BlockListUIView.self).first?.engine)
        chosen.answer()

        try await poll { renderedText(of: document) == "One\n\n![shot](assets/shot.png)Two\n" }
        await model.deactivate()
    }

    private func renderedText(of document: OpenDocument) -> String? {
        document.session?.document.map { String(utf8: MarkdownSerializer.serialize($0).bytes) }
    }

    /// A window shown, not key (`iOS/AGENTS.md`).
    func shownWindow() throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.isHidden = false
        return window
    }
}

/// A workspace in an iPad window whose size class changes, at which SwiftUI makes its editors again.
@MainActor
private struct ResizedScreen {
    let window: UIWindow
    private let hosting: UIHostingController<WorkspaceScreen>

    init(_ model: WorkspaceWindowModel, in window: UIWindow) {
        self.window = window
        hosting = UIHostingController(rootView: WorkspaceScreen(model: model))
        window.rootViewController?.addChild(hosting)
        window.rootViewController?.view.addSubview(hosting.view)
        size(compact: false)
    }

    /// The view that took over from `old`.
    func resize<V: UIView>(compact: Bool, replacing old: V) async throws -> V {
        size(compact: compact)
        let deadline = ContinuousClock.now + .seconds(30)
        while old.window != nil || views(V.self).count != 1 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        let view = try #require(views(V.self).first)
        view.layoutIfNeeded()
        return view
    }

    func views<V: UIView>(_ type: V.Type) -> [V] {
        func found(in view: UIView) -> [V] {
            [view as? V].compactMap(\.self) + view.subviews.flatMap(found)
        }
        return found(in: window)
    }

    func size(compact: Bool) {
        hosting.traitOverrides.horizontalSizeClass = compact ? .compact : .regular
        hosting.view.frame = CGRect(x: 0, y: 0, width: compact ? 380 : 820, height: 800)
        hosting.view.layoutIfNeeded()
    }
}

/// The picker, answered with `shot.png` when the test says.
@MainActor
private final class ChosenShot {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var asked: CheckedContinuation<ChosenImages, Never>?

    var isAsked: Bool { asked != nil }
    var shot: URL { folder.appendingPathComponent("shot.png") }

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        try #require(image.pngData()).write(to: shot)
    }

    func choose() async -> ChosenImages {
        await withCheckedContinuation { asked = $0 }
    }

    func answer() {
        asked?.resume(returning: ChosenImages(files: [shot]))
        asked = nil
    }

    func cleanUp() {
        // A task still waiting would leak.
        answer()
        try? FileManager.default.removeItem(at: folder)
    }
}
