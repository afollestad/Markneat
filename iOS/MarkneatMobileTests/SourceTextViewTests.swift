import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing
import UIKit

@testable import MarkneatMobile

@MainActor
struct SourceTextViewTests {
    private let controller = SourceEditorController()
    private let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
    private let coordinator: SourceEditorView.Coordinator

    init() {
        coordinator = SourceEditorView.Coordinator(controller: controller)
        view.delegate = coordinator
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.host = view
    }

    @Test func commandIsItsOwnUndoStepAfterTyping() async throws {
        var changes = 0
        controller.onTextChange = { changes += 1 }
        controller.load("Hello world")
        view.selectSource(NSRange(location: 11, length: 0))
        view.insertText("!")
        try await endEvent()
        view.selectSource(NSRange(location: 0, length: 5))
        view.run(.toggle(.bold))
        try await endEvent()
        #expect(view.string == "**Hello** world!")
        #expect(changes > 1)

        view.undoManager?.undo()
        #expect(view.string == "Hello world!")
        view.undoManager?.undo()
        #expect(view.string == "Hello world")
    }

    /// Waits for the run loop to close the undo group UIKit opens for each event, as it does between keys.
    private func endEvent() async throws {
        try await waitUntil { view.undoManager?.groupingLevel == 0 }
    }

    @Test func loadForgetsUndo() {
        controller.load("a")
        view.insertText("b")
        controller.load("c")
        #expect(view.undoManager?.canUndo == false)
    }

    @Test func loadBeforeSizingShowsTheTop() {
        view.frame = .zero
        controller.load(String(repeating: "Line\n", count: 200))
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        view.layoutIfNeeded()
        #expect(view.contentOffset.y == -view.adjustedContentInset.top)
    }

    /// Coloring the front matter at the old offset is what brings it back, and only once the file has been reloaded.
    @Test func reloadWhileScrolledShowsTheTop() {
        let text = "---\ntitle: X\n---\n" + String(repeating: "Line\n", count: 400)
        controller.load(text)
        view.layoutIfNeeded()
        controller.load(text)
        view.layoutIfNeeded()
        view.contentOffset.y = 2000
        view.layoutIfNeeded()
        controller.load(text)
        #expect(view.contentOffset.y == -view.adjustedContentInset.top)
    }

    @Test func compositionIsAChangeOnlyOnceItLands() {
        var changes = 0
        var composing: [Bool] = []
        controller.onTextChange = { changes += 1 }
        controller.onComposingChange = { composing.append($0) }
        controller.load("")
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        #expect(changes == 0)
        #expect(controller.isComposing)

        controller.finishComposition()
        #expect(changes == 1)
        #expect(composing == [true, false])
        #expect(controller.currentText() == "か")
    }

    @Test func emptiedCompositionIsAChangeOnlyOverASelection() {
        var changes = 0
        controller.onTextChange = { changes += 1 }
        controller.load("Hello")
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        view.setAttributedMarkedText(NSAttributedString(string: "か"), selectedRange: NSRange(location: 1, length: 0))
        view.setAttributedMarkedText(NSAttributedString(), selectedRange: NSRange(location: 0, length: 0))
        #expect(changes == 0)
        #expect(!controller.isComposing)

        view.selectSource(NSRange(location: 0, length: 5))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))
        view.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        #expect(changes > 0)
        #expect(controller.currentText() == "")
    }

    @Test func loadTakesACompositionUnreported() {
        var changes = 0
        controller.onTextChange = { changes += 1 }
        controller.load("")
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0))

        controller.load("Theirs")
        #expect(changes == 0)
        #expect(!controller.isComposing)
        #expect(controller.currentText() == "Theirs")
    }

    @Test func colorsTheLinesShown() {
        controller.load("# Title\n\nText\n")
        view.layoutIfNeeded()
        let color = view.textStorage.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? UIColor
        #expect(color == .systemPink)
    }

    @Test func colorsTheLinesScrolledTo() {
        controller.load(String(repeating: "Text\n", count: 400) + "# End\n")
        view.layoutIfNeeded()
        view.contentOffset.y = view.contentSize.height - view.bounds.height
        view.layoutIfNeeded()
        let end = view.textStorage.length - 4
        let color = view.textStorage.attribute(.foregroundColor, at: end, effectiveRange: nil) as? UIColor
        #expect(color == .systemPink)
    }

    @Test func formatKeysActOnlyWhereTheyCan() throws {
        controller.load("Hello")
        let bold = try #require(view.keyCommands?.first { $0.input == "b" && $0.modifierFlags == .command })
        let action = try #require(bold.action)
        #expect(view.canPerformAction(action, withSender: bold))
        view.isEditable = false
        #expect(!view.canPerformAction(action, withSender: bold))
    }
}
