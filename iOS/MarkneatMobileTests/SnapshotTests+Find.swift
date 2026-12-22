import MarkneatEditorCore
import MarkneatKit
import Testing
import UIKit

@testable import MarkneatMobile

/// Find and Replace through a find session over the rendered view, as its find navigator drives one.
extension SnapshotTests {
    @Test func findHighlightsSelectsAndReplacesMatches() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("A cat.\n\nConcat cat.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let find = editor.view.find
        let session = UITextSearchingFindSession(searchableObject: find)

        session.performSearch(query: "cat", options: nil)
        await find.search?.value
        #expect(session.resultCount == 3)
        session.highlightNextResult(in: .forward)
        #expect(editor.view.engine.findSelectedRange() == NSRange(location: 2, length: 3))
        find.updateHighlights()
        #expect(editor.view.canvas.findHighlights.current.count == 1)
        #expect(editor.view.canvas.findHighlights.found.count == 2)

        session.performSingleReplacement(query: "cat", replacementString: "kitten", options: nil)
        #expect(editor.markdown == "A kitten.\n\nConcat cat.\n")
        // As the app's binding shows the commit again, once SwiftUI updates.
        editor.view.engine.document = editor.view.engine.document
        await find.search?.value
        #expect(session.resultCount == 2)
        session.highlightNextResult(in: .forward)
        session.performSingleReplacement(query: "cat", replacementString: "kitten", options: nil)
        #expect(editor.markdown == "A kitten.\n\nConkitten cat.\n")
        session.replaceAll(searchQuery: "cat", replacementString: "dog", options: nil)
        #expect(editor.markdown == "A kitten.\n\nConkitten dog.\n")
        find.updateHighlights()
        #expect(editor.view.canvas.findHighlights == FindHighlights())
    }
}

extension SnapshotTests {
    @Test func closingFindGivesTheKeyboardBackAtTheMatch() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("A cat.\n\nConcat cat.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let interaction = editor.view.findInteraction

        editor.view.canvas.find(nil)
        #expect(interaction.isFindNavigatorVisible)
        #expect(editor.view.keyboard == .findBar)
        let session = try #require(interaction.activeFindSession)
        session.performSearch(query: "cat", options: nil)
        await editor.view.find.search?.value
        session.highlightNextResult(in: .forward)
        session.highlightNextResult(in: .forward)
        interaction.dismissFindNavigator()
        await Task.yield()

        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.engine.selection == nil)
        editor.view.find.updateHighlights()
        #expect(editor.view.canvas.findHighlights == FindHighlights())
        #expect(editor.view.engine.findSelectedRange() == NSRange(location: 10, length: 3))
    }

    /// In a block too long to show whole, the caret lands after the replacement, in its segment.
    @Test func closingFindAfterAReplaceInALongBlockLeavesTheCaretInItsSegment() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let code = (0..<2_000).map { "line \($0)" }.joined(separator: "\n")
        editor.show("Intro.\n\n```\n\(code)\n```\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let engine = editor.view.engine
        let id = try #require(engine.document?.leaves[1].id)
        let count = try #require(engine.segmented[id]).segmentCount
        let interaction = editor.view.findInteraction
        editor.view.canvas.find(nil)
        let session = try #require(interaction.activeFindSession)
        session.performSearch(query: "line 1990", options: nil)
        await editor.view.find.search?.value
        session.highlightNextResult(in: .forward)
        session.performSingleReplacement(query: "line 1990", replacementString: "REPLACED", options: nil)
        interaction.dismissFindNavigator()
        await Task.yield()

        #expect(editor.markdown.contains("\nREPLACED\nline 1991"))
        #expect(engine.segmented[id]?.segmentCount == count)
        #expect(engine.selection == nil)
        let offset = (code as NSString).range(of: "line 1990").location + "REPLACED".utf16.count
        #expect(engine.caretPosition() == DocumentPosition(index: 1, offset: offset))
        let block = try #require(editor.view.canvas.editedBlock)
        #expect(block.string.contains("REPLACED"))
    }

    @Test func closingFindOpenedFromAHeaderFieldGivesTheKeyboardToTheMatch() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("---\ntitle: Old\n---\n\nA cat.\n", caretAt: DocumentPosition(index: 1, offset: 0))
        let header = try #require(editor.view.engine.frontMatterHeader?.host as? FrontMatterHeaderUIHost)
        try #require(header.giveKeyboard(to: header.inputs()[0]))
        let interaction = editor.view.findInteraction

        editor.view.canvas.find(nil)
        let session = try #require(interaction.activeFindSession)
        session.performSearch(query: "cat", options: nil)
        await editor.view.find.search?.value
        session.highlightNextResult(in: .forward)
        interaction.dismissFindNavigator()
        await Task.yield()

        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.engine.findSelectedRange() == NSRange(location: 21, length: 3))
    }

    @Test func closingFindInAReadOnlyNoteKeepsTheMatchSelected() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("A cat.\n\nConcat cat.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        editor.view.engine.isEditable = false
        try await poll { editor.view.canvas.textInteraction.textInteractionMode == .nonEditable }
        editor.view.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 1))
        try #require(editor.view.canvas.becomeFirstResponder())
        let interaction = editor.view.findInteraction

        editor.view.canvas.find(nil)
        let session = try #require(interaction.activeFindSession)
        session.performSearch(query: "cat", options: nil)
        await editor.view.find.search?.value
        session.highlightNextResult(in: .forward)
        session.highlightNextResult(in: .forward)

        interaction.dismissFindNavigator()
        await Task.yield()

        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.canvas.selectionDisplay?.isActivated == true)
        #expect(editor.view.canvas.target(forAction: #selector(UIResponder.findAndReplace(_:)), withSender: nil) == nil)
        #expect(editor.view.engine.findSelectedRange() == NSRange(location: 10, length: 3))
    }

    @Test(arguments: [true, false])
    func aFieldThatClosesFindKeepsTheKeyboard(isEditable: Bool) async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("A cat.\n\nConcat cat.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        editor.view.engine.isEditable = isEditable
        try await poll { (editor.view.canvas.textInteraction.textInteractionMode == .editable) == isEditable }
        editor.view.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 1))
        try #require(editor.view.canvas.becomeFirstResponder())
        let field = UITextField()
        editor.view.window?.addSubview(field)
        defer { field.removeFromSuperview() }
        editor.view.canvas.find(nil)
        let session = try #require(editor.view.findInteraction.activeFindSession)
        session.performSearch(query: "cat", options: nil)
        await editor.view.find.search?.value
        session.highlightNextResult(in: .forward)

        // Stands in for UIKit's find field taking the keyboard back before the canvas would, as find's end posts for the canvas.
        let takeBack = NotificationCenter.default.addObserver(forName: nil, object: editor.view.canvas, queue: nil) { _ in
            MainActor.assumeIsolated {
                _ = field.resignFirstResponder()
            }
        }
        defer { NotificationCenter.default.removeObserver(takeBack) }
        // The find bar keeps the keyboard until the keyboard has come up for it: seconds on a cold simulator.
        let deadline = ContinuousClock.now + .seconds(30)
        while !field.becomeFirstResponder() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!editor.view.findInteraction.isFindNavigatorVisible)
        while field.isFirstResponder {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        let turn = { RunLoop.main.run(until: .now) }
        for _ in 0..<5 {
            await Task.yield()
            turn()
        }

        #expect(!editor.view.canvas.isFirstResponder)
    }

    @Test func aReloadUnderOpenFindSearchesAgain() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("A cat.\n", caretAt: DocumentPosition(index: 0, offset: 0))
        editor.view.canvas.find(nil)
        let session = try #require(editor.view.findInteraction.activeFindSession)
        session.performSearch(query: "cat", options: nil)
        await editor.view.find.search?.value
        #expect(session.resultCount == 1)

        editor.view.engine.setDocument(MarkdownParser.parse(SourceBuffer("A cat.\n\nAnother cat.\n")))
        await editor.view.find.search?.value

        #expect(session.resultCount == 2)
    }

    /// Find began without the keyboard, which the person then took at the match.
    @Test func findClosingWithTheKeyboardInAMatchLeavesItsBlocksSource() async throws {
        let editor = try Editor()
        defer { editor.close() }
        editor.show("Intro.\n\n<div>cat</div>\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let find = editor.view.find
        let session = UITextSearchingFindSession(searchableObject: find)
        session.performSearch(query: "cat", options: nil)
        await find.search?.value
        session.highlightNextResult(in: .forward)
        #expect(editor.view.engine.revealedBlock != nil)

        find.findInteraction(editor.view.findInteraction, didEnd: session)

        #expect(editor.view.canvas.isFirstResponder)
        #expect(editor.view.engine.revealedBlock != nil)
    }

    @Test func highlightsFollowCodeScrolledSideways() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let line = String(repeating: "filler ", count: 30) + "needle"
        editor.show("Intro.\n\n```\n\(line)\n```\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let find = editor.view.find
        let session = UITextSearchingFindSession(searchableObject: find)
        session.performSearch(query: "needle", options: nil)
        await find.search?.value
        session.highlightNextResult(in: .forward)
        find.updateHighlights()
        let shown = try #require(editor.view.canvas.findHighlights.current.first)
        let host = try #require(editor.view.canvas.subviews.lazy.compactMap { $0 as? CodeBlockUIHost }.first { $0.contentOffset.x > 0 })

        host.contentOffset.x = 0

        #expect(editor.view.canvas.findHighlights.current.first != shown)
    }

    /// Taller than the screen, the HTML block shows rendered, outlined whole once for all its matches.
    @Test func aTallRenderedBlockShowsItsMatches() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let paragraphs = (0..<60).map { "<p>Line \($0) zq</p>" }.joined(separator: "\n")
        editor.show("Intro zq.\n\n<div>\n\(paragraphs)\n</div>\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let find = editor.view.find
        let session = UITextSearchingFindSession(searchableObject: find)
        session.performSearch(query: "zq", options: nil)
        await find.search?.value
        session.highlightNextResult(in: .forward)

        find.updateHighlights()

        #expect(editor.view.canvas.findHighlights.found.count { $0.height > editor.view.bounds.height } == 1)
    }

    @Test func aLongBlocksMatchesShowOnTheirLinesInSight() async throws {
        let editor = try Editor()
        defer { editor.close() }
        let code = (0..<2_000).map { $0 < 1_500 ? "line \($0)" : "zq \($0)" }.joined(separator: "\n")
        editor.show("Intro.\n\n```\n\(code)\n```\n", caretAt: DocumentPosition(index: 0, offset: 0))
        let find = editor.view.find
        let session = UITextSearchingFindSession(searchableObject: find)
        session.performSearch(query: "zq", options: nil)
        await find.search?.value
        session.highlightNextResult(in: .backward)

        find.updateHighlights()

        let highlights = editor.view.canvas.findHighlights
        let line = editor.view.engine.theme.pointsPerEm * 3
        let shown = editor.view.bounds.insetBy(dx: 0, dy: -line)
        #expect(highlights.current.count == 1 && !highlights.found.isEmpty)
        #expect((highlights.current + highlights.found).allSatisfy { $0.height < line && $0.intersects(shown) })
    }
}
