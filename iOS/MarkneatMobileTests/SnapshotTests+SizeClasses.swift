import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import MarkneatUI
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    /// Animated, SwiftUI can keep either view.
    @Test(arguments: [false, true], [false, true])
    func anotherSizeClassKeepsTheCaretAndTheKeyboard(showsSource: Bool, animated: Bool) async throws {
        // Animating a size class crashes an iPhone's split view.
        guard !animated || UIDevice.current.userInterfaceIdiom == .pad else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: "One\n\nTwo\n")
        model.showsSource = showsSource
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        func editor() -> UIView? {
            let views: [UIView] = showsSource ? screen.views(SourceTextView.self) : screen.views(BlockListUIView.self).map(\.canvas)
            return views.count == 1 ? views[0] : nil
        }
        func text() -> String? {
            showsSource ? document.editor.currentText() : renderedText(of: document)
        }
        try await poll {
            showsSource ? document.editor.host?.isInWindow == true && document.editor.currentText() == "One\n\nTwo\n"
                : document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true
        }
        if showsSource {
            document.editor.select(6)
            #expect(editor()?.becomeFirstResponder() == true)
        } else {
            document.renderedEditor.placeCaret(at: DocumentPosition(index: 1, offset: 1))
        }
        #expect(editor()?.isFirstResponder == true)

        for compact in [true, false] {
            if animated {
                UIView.animate(withDuration: 0.3) { screen.size(compact: compact) }
                try await Task.sleep(for: .milliseconds(600))
            } else {
                screen.size(compact: compact)
            }
            try await poll { editor()?.isFirstResponder == true }
            (editor() as? any UIKeyInput)?.insertText("x")
            document.renderedEditor.finishComposition()
        }
        #expect(text() == "One\n\nTxxwo\n")

        editor()?.resignFirstResponder()
        // A turn on, as a person's tap would be.
        try await Task.sleep(for: .milliseconds(50))
        screen.size(compact: true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(editor()?.isFirstResponder == false, "The keyboard stays down")
        await model.deactivate()
    }

    @Test func anotherSizeClassKeepsThePlaceScrolledToFromTheCaret() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let model = try await openLockedNote(in: profile, text: (0..<200).map { "Paragraph \($0)" }.joined(separator: "\n\n") + "\n")
        model.showsSource = false
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        try await poll {
            document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true
        }
        document.renderedEditor.placeCaret(at: DocumentPosition(index: 0, offset: 1))
        document.renderedEditor.engine?.scroll(toLeaf: 90)
        try await poll { document.renderedEditor.engine?.topPlace()?.leaf == 90 }

        for compact in [true, false] {
            screen.size(compact: compact)
            try await poll { screen.views(BlockListUIView.self).map(\.canvas.isFirstResponder) == [true] }
            #expect(document.renderedEditor.engine?.topPlace()?.leaf == 90)
            #expect(document.renderedEditor.caret() == DocumentPosition(index: 0, offset: 1))
        }
        await model.deactivate()
    }

    @Test(arguments: [false, true])
    func anotherSizeClassKeepsThePlaceInABlockTallerThanTheView(showsCaret: Bool) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let code = (0..<300).map { "code \($0)" }.joined(separator: "\n")
        let model = try await openLockedNote(in: profile, text: "```\n\(code)\n```\n")
        model.showsSource = false
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        try await poll {
            document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true
        }
        document.renderedEditor.placeCaret(at: DocumentPosition(index: 0, offset: 1))
        let list = try #require(screen.views(BlockListUIView.self).first)
        list.contentOffset.y = 2500
        list.layoutIfNeeded()
        if showsCaret {
            let place = try #require(list.engine.position(at: CGPoint(x: 100, y: list.engine.visibleTop + 150)))
            list.engine.restoreCaret(at: place)
        }

        screen.size(compact: true)

        try await poll { screen.views(BlockListUIView.self).map(\.canvas.isFirstResponder) == [true] }
        let next = try #require(screen.views(BlockListUIView.self).first)
        #expect(abs(next.contentOffset.y - 2500) < 100)
        await model.deactivate()
    }

    /// Narrower, the text above it wraps to more lines.
    @Test func anotherSizeClassKeepsASelectionInView() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let paragraph = String(repeating: "Some words that wrap. ", count: 12)
        let model = try await openLockedNote(in: profile, text: Array(repeating: paragraph, count: 60).joined(separator: "\n\n") + "\n")
        model.showsSource = false
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        try await poll {
            document.renderedEditor.engine?.host.isInWindow == true && document.renderedEditor.engine?.isEditable == true
        }
        let list = try #require(screen.views(BlockListUIView.self).first)
        let place = try #require(list.engine.position(at: CGPoint(x: 100, y: list.engine.visibleBottom - 60)))
        let start = DocumentPosition(index: place.index, offset: 0)
        let end = DocumentPosition(index: place.index, offset: 4)
        list.engine.select(from: start, to: end, backward: false)

        screen.size(compact: true)

        try await poll { screen.views(BlockListUIView.self).map(\.canvas.isFirstResponder) == [true] }
        let next = try #require(document.renderedEditor.engine)
        #expect(document.renderedEditor.selectedRange()?.end == end)
        let line = next.caretLine(at: start, isEnd: false, next.columnGeometry())
        #expect(line.top >= next.visibleTop && line.bottom <= next.visibleBottom)
        await model.deactivate()
    }

    /// UIKit would scroll it back to the caret with the keyboard.
    @Test func anotherSizeClassLeavesSourceScrolledFromItsCaretWithoutTheKeyboard() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let text = (0..<200).map { "Line \($0)\n" }.joined()
        let model = try await openLockedNote(in: profile, text: text)
        model.showsSource = true
        let screen = try ResizedScreen(model, in: shownWindow())
        defer { screen.window.isHidden = true }
        let document = try #require(model.document)
        try await poll { document.editor.host?.isInWindow == true && document.editor.currentText() == text }
        document.editor.select(1)
        let old = try #require(screen.views(SourceTextView.self).first)
        #expect(old.becomeFirstResponder())
        old.setContentOffset(CGPoint(x: 0, y: 2000), animated: false)
        old.layoutIfNeeded()
        let shown = try #require(old.shownCharacters())

        let next = try await screen.resize(compact: true, replacing: old)
        try await Task.sleep(for: .milliseconds(50))

        #expect(!next.isFirstResponder)
        #expect(next.selectedRange.location == 1)
        let place = try #require(next.shownCharacters()).location
        #expect(abs(place - shown.location) < 20, "The same lines")
        await model.deactivate()
    }

    /// SwiftUI makes the next view before or after the keyboard leaves the last one.
    @Test func aRenderedViewReplacedBeforeTheKeyboardLeavesItHandsItOver() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let caret = DocumentPosition(index: 1, offset: 1)
        editor.show("One\n\nTwo\n", caretAt: caret)
        #expect(editor.view.canvas.isFirstResponder)
        let next = BlockListUIView(theme: EditorTheme(textSize: 15))
        next.frame = editor.view.frame
        next.engine.setDocument(editor.view.engine.document)
        next.engine.isEditable = true
        editor.view.superview?.addSubview(next)
        next.layoutIfNeeded()
        editor.controller.attach(next.engine)
        #expect(editor.view.canvas.isFirstResponder)

        editor.view.removeFromSuperview()

        try await poll { next.canvas.isFirstResponder }
        #expect(editor.controller.caret() == caret)
        _ = next.canvas.resignFirstResponder()
    }

    @Test func aSourceViewReplacedBeforeTheKeyboardLeavesItHandsItOver() async throws {
        let window = try shownWindow()
        defer { window.isHidden = true }
        let controller = SourceEditorController()
        func newView() -> SourceTextView {
            let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
            view.frame = CGRect(x: 0, y: 0, width: 390, height: 600)
            window.rootViewController?.view.addSubview(view)
            controller.host = view
            return view
        }
        controller.load("One\n\nTwo\n")
        let old = newView()
        controller.select(6)
        #expect(old.becomeFirstResponder())
        let next = newView()
        #expect(old.isFirstResponder)

        old.removeFromSuperview()

        try await poll { next.isFirstResponder }
        #expect(next.selectedRange.location == 6)
    }
}

/// A workspace in an iPad window whose size class changes, at which SwiftUI makes its editors again.
@MainActor
struct ResizedScreen {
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
