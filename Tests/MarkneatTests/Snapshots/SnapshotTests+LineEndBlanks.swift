import AppKit
@testable import MarkneatEditor
@testable import MarkneatEditorCore
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// Places across a space typed before a line break, which Markdown can't hold: the text source mode and a workspace
/// search read is written without it, and so is the document a save re-bases on, while the rendered view keeps showing it.
extension SnapshotTests {
    /// `Note.md` (`abc`, `def ghi` on the next line, then `Next.`) open, with a space typed at the end of its first line,
    /// as `state` leaves it.
    @MainActor
    private static func typedBlank(_ state: BlankState) async throws -> (hosted: HostedWorkspace, list: BlockListView) {
        let hosted = try await HostedWorkspace(files: ["Note.md": "abc\ndef ghi\n\nNext.\n"], open: "Note.md")
        do {
            let list = try await hosted.list()
            let session = try #require(hosted.window.document?.session)
            list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 3))
            let block = try #require(hosted.host.firstResponder as? TextBlockView)
            block.insertText(" ", replacementRange: block.selectedRange())
            if state != .unsaved {
                await session.save()
                try #require(!session.hasUnsavedChanges)
            }
            if state == .savedThenEdited {
                // This edit's commit takes the space back into the session's document, which the view then shows.
                list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
                let next = try #require(hosted.host.firstResponder as? TextBlockView)
                next.insertText("X", replacementRange: next.selectedRange())
            }
            try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: 0)]?.view.textBlock.string == "abc  def ghi")
            return (hosted, list)
        } catch {
            hosted.close()
            throw error
        }
    }

    /// Source mode takes up the rendered view's caret at the same text: between the space and the line break is the
    /// end of the first line, and before `ghi` is before it, not a unit along.
    @Test(arguments: BlankState.allCases, [(shown: 4, source: 3), (shown: 9, source: 8)])
    @MainActor
    func sourceModeTakesUpTheCaretAcrossABlankItsTextLacks(_ state: BlankState, place: (shown: Int, source: Int)) async throws {
        let (hosted, list) = try await Self.typedBlank(state)
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: place.shown))
        await hosted.window.toggleSource()
        #expect(await hosted.settle { document.isTextLoaded })
        #expect(document.editor.currentText().hasPrefix("abc\ndef ghi\n"))
        #expect(document.editor.selectedLocation() == place.source)
        await hosted.window.deactivate()
    }

    /// The rendered view takes up source mode's caret at the same text, whether or not it shows the space again.
    @Test(arguments: BlankState.allCases)
    @MainActor
    func theRenderedViewTakesUpTheCaretAcrossABlankSourceModeLacks(_ state: BlankState) async throws {
        let (hosted, _) = try await Self.typedBlank(state)
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        await hosted.window.toggleSource()
        #expect(await hosted.settle { document.isTextLoaded })
        document.editor.select((document.editor.currentText() as NSString).range(of: "ghi").location)
        await hosted.window.toggleSource()
        _ = try await hosted.list()
        var block: TextBlockView?
        #expect(await hosted.settle {
            block = hosted.host.firstResponder as? TextBlockView
            return block != nil
        })
        let shown = try #require(block)
        #expect(shown.selectedRange() == NSRange(location: (shown.string as NSString).range(of: "ghi").location, length: 0))
        await hosted.window.deactivate()
    }

    /// A workspace search's match, found in the file, selects its text in the rendered view.
    @Test(arguments: BlankState.allCases)
    @MainActor
    func aSearchMatchSelectsItsTextAcrossABlankTheFileLacks(_ state: BlankState) async throws {
        let (hosted, _) = try await Self.typedBlank(state)
        defer { hosted.close() }
        let file = "abc\ndef ghi\n\nNext.\n" as NSString
        let found = file.range(of: "ghi")
        let match = WorkspaceSearchMatch(id: 0, line: 1, preview: "def ghi", highlight: 4..<7, sourceRange: found.location..<NSMaxRange(found))
        await hosted.window.openSearchMatch(match, in: WorkspaceSearchResult(path: "Note.md", query: "ghi", matches: [match], isTruncated: false))
        var block: TextBlockView?
        #expect(await hosted.settle {
            block = hosted.host.firstResponder as? TextBlockView
            return block.map { $0.selectedRange().length > 0 } ?? false
        })
        let shown = try #require(block)
        #expect((shown.string as NSString).substring(with: shown.selectedRange()) == "ghi")
        await hosted.window.deactivate()
    }

    /// Find's Replace changes the text it found in the blank's own block, at offsets in the view's document, whichever
    /// document the session's edit lands in: before a save, after it, or after the view's next edit.
    @Test(arguments: BlankState.allCases)
    @MainActor
    func findsReplaceChangesTheTextItFoundAcrossABlankTheFileLacks(_ state: BlankState) async throws {
        let (hosted, list) = try await Self.typedBlank(state)
        defer { hosted.close() }
        let session = try #require(hosted.window.document?.session)
        let found = (DocumentText(try #require(list.engine.document)).text(ofLeaf: 0) as NSString).range(of: "def")
        list.replaceFound(found, with: "XYZ")
        await session.save()
        #expect(String(utf8: try #require(session.document).source.bytes).hasPrefix("abc\nXYZ ghi\n\n"))
        await hosted.window.deactivate()
    }

    /// Writing Tools changes the text it was given in the block after the blank's, at offsets counted through the view's
    /// document, before a save, after it, or after the view's next edit.
    @Test(arguments: BlankState.allCases)
    @MainActor
    func writingToolsChangesTheTextItWasGivenAfterABlankTheFileLacks(_ state: BlankState) async throws {
        let (hosted, list) = try await Self.typedBlank(state)
        defer { hosted.close() }
        let session = try #require(hosted.window.document?.session)
        let tools = list.writingTools
        let coordinator = try #require(list.canvas.writingToolsCoordinator)
        let next = try #require(list.engine.document).content(at: 1).length
        list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: next))
        tools.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(tools.makeContexts(for: .userSelection).first)
        let range = (context.attributedString.string as NSString).range(of: "Next")
        #expect(tools.replace(range, in: context, with: NSAttributedString(string: "Then")) != nil)
        tools.writingToolsCoordinator(coordinator, willChangeTo: .inactive) {}
        await session.save()
        // (`XThen.` once the view's next edit typed `X` there.)
        let saved = String(utf8: try #require(session.document).source.bytes)
        #expect(saved.hasSuffix("Then.\n") && saved.hasPrefix("abc\ndef ghi\n\n") && !saved.contains("Next"))
        await hosted.window.deactivate()
    }

    /// A Writing Tools session given its text before a save changes that text after it: the save re-bases the session's
    /// document without the space the text Writing Tools has still holds.
    @Test
    @MainActor
    func writingToolsAcrossASaveChangesTheTextItWasGiven() async throws {
        let (hosted, list) = try await Self.typedBlank(.unsaved)
        defer { hosted.close() }
        let session = try #require(hosted.window.document?.session)
        let tools = list.writingTools
        let coordinator = try #require(list.canvas.writingToolsCoordinator)
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 5))
        tools.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(tools.makeContexts(for: .userSelection).first)
        await session.save()
        let text = context.attributedString.string as NSString
        #expect(tools.replace(text.range(of: "Next"), in: context, with: NSAttributedString(string: "Then")) != nil)
        #expect(tools.replace(text.range(of: "def"), in: context, with: NSAttributedString(string: "DEF")) != nil)
        tools.writingToolsCoordinator(coordinator, willChangeTo: .inactive) {}
        await session.save()
        #expect(String(utf8: try #require(session.document).source.bytes) == "abc\nDEF ghi\n\nThen.\n")
        await hosted.window.deactivate()
    }

    /// Undo and redo of the space after a save put it back with the caret after it, where typing goes on.
    @Test
    @MainActor
    func undoingAndRedoingTheSpaceAfterASaveKeepsItsCaret() async throws {
        let (hosted, _) = try await Self.typedBlank(.saved)
        defer { hosted.close() }
        let session = try #require(hosted.window.document?.session)
        let undo = try #require(hosted.window.document).renderedEditor.undoManager
        undo.undo()
        undo.redo()
        var block: TextBlockView?
        #expect(await hosted.settle {
            block = hosted.host.firstResponder as? TextBlockView
            return block != nil
        })
        let shown = try #require(block)
        #expect(shown.string == "abc  def ghi")
        shown.insertText("x", replacementRange: shown.selectedRange())
        await session.save()
        #expect(String(utf8: try #require(session.document).source.bytes).hasPrefix("abc x\ndef ghi\n"))
        await hosted.window.deactivate()
    }

    /// The view's first edit after the save keeps the blank in the view's document, which its block shows: find's text is
    /// what the view shows, and every offset past the block stays where it was before the edit (find's bar keeps its own
    /// across a Replace).
    @Test
    @MainActor
    func theFirstEditAfterASaveKeepsTheBlankItsBlockShows() async throws {
        let (hosted, list) = try await Self.typedBlank(.saved)
        defer { hosted.close() }
        let before = DocumentText(try #require(list.engine.document)).start(ofLeaf: 1)
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 5))
        let next = try #require(hosted.host.firstResponder as? TextBlockView)
        next.insertText("X", replacementRange: next.selectedRange())
        let text = DocumentText(try #require(list.engine.document))
        #expect(text.text(ofLeaf: 0) == "abc  def ghi")
        #expect(text.start(ofLeaf: 1) == before)
        await hosted.window.deactivate()
    }

    /// The caret's empty paragraph made below a last code block after the save, which changes nothing the file holds,
    /// takes the blank back all the same, which does: the session's document counts as unsaved, so ⌘/ writes it out
    /// afresh rather than mapping through blocks that no longer point into the file, and the caret carries both ways.
    @Test
    @MainActor
    func theEmptyParagraphBelowALastBlockAfterASaveKeepsPlacesRight() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "abc\ndef ghi\n\n```\ncode\n```\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let document = try #require(hosted.window.document)
        let session = try #require(document.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 3))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        block.insertText(" ", replacementRange: block.selectedRange())
        await session.save()
        try #require(!session.hasUnsavedChanges)
        list.engine.clickedBelowLastBlock()
        #expect(session.hasUnsavedChanges)

        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 9))
        await hosted.window.toggleSource()
        #expect(await hosted.settle { document.isTextLoaded })
        let text = document.editor.currentText() as NSString
        #expect(document.editor.selectedLocation() == text.range(of: "ghi").location)
        await hosted.window.toggleSource()
        _ = try await hosted.list()
        var shown: TextBlockView?
        #expect(await hosted.settle {
            shown = hosted.host.firstResponder as? TextBlockView
            return shown != nil
        })
        let view = try #require(shown)
        #expect(view.selectedRange() == NSRange(location: (view.string as NSString).range(of: "ghi").location, length: 0))
        await hosted.window.deactivate()
    }

    /// A paragraph too long for a commit to take its blank back (`BlockListEngine.takesWithin`) shows it once another
    /// block's edit gives the view the document the save re-based: source mode takes up the caret there at the same text.
    @Test
    @MainActor
    func sourceModeTakesUpTheCaretInABlockPastWhatACommitTakesBack() async throws {
        let line = String(repeating: "abcd ", count: BlockListEngine.takesWithin / 5 + 1) + "end"
        let hosted = try await HostedWorkspace(files: ["Note.md": line + "\ndef ghi\n\nNext.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let document = try #require(hosted.window.document)
        let session = try #require(document.session)
        let end = (line as NSString).length
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: end))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        block.insertText(" ", replacementRange: block.selectedRange())
        await session.save()
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let next = try #require(hosted.host.firstResponder as? TextBlockView)
        next.insertText("X", replacementRange: next.selectedRange())
        try #require(list.engine.document.map { PlainTextProjection.text(of: $0.content(at: 0)).utf16.count } == end + 8)

        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: end + 6))
        await hosted.window.toggleSource()
        #expect(await hosted.settle { document.isTextLoaded })
        let text = document.editor.currentText() as NSString
        #expect(document.editor.selectedLocation() == text.range(of: "ghi").location)
        await hosted.window.deactivate()
    }

    /// Find's Replace All after a save lands on its text in blocks past what a commit takes back
    /// (`BlockListEngine.takesAtMost`), which still show a blank the session's document lacks: the first Replace All leaves
    /// one beside a soft break in each block, the second replaces text after it.
    @Test
    @MainActor
    func replaceAllPastWhatACommitTakesBackLandsOnItsText() async throws {
        let count = BlockListEngine.takesAtMost + 6
        let file = (0..<count).map { "Item \($0) TODO\nnext \($0)" }.joined(separator: "\n\n") + "\n"
        let hosted = try await HostedWorkspace(files: ["Note.md": file], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        try Self.replaceAll(in: list, "TODO", with: "")
        await session.save()
        try Self.replaceAll(in: list, "next", with: "after")
        await session.save()
        let expected = (0..<count).map { "Item \($0)\nafter \($0)" }.joined(separator: "\n\n") + "\n"
        #expect(String(utf8: try #require(session.document).source.bytes) == expected)
        await hosted.window.deactivate()
    }

    /// Writing Tools in a short paragraph below one too long for a commit to take its blank back
    /// (`BlockListEngine.takesWithin`), after a save, changes the text it was given.
    @Test
    @MainActor
    func writingToolsBelowABlockPastWhatACommitTakesBackChangesItsText() async throws {
        let line = String(repeating: "abcd ", count: BlockListEngine.takesWithin / 5 + 1) + "end"
        let hosted = try await HostedWorkspace(files: ["Note.md": line + "\nmore\n\nNext words here.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: (line as NSString).length))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        block.insertText(" ", replacementRange: block.selectedRange())
        await session.save()
        let tools = list.writingTools
        let coordinator = try #require(list.canvas.writingToolsCoordinator)
        let next = try #require(list.engine.document).content(at: 1).length
        list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: next))
        tools.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(tools.makeContexts(for: .userSelection).first)
        let range = (context.attributedString.string as NSString).range(of: "words")
        #expect(tools.replace(range, in: context, with: NSAttributedString(string: "WORDS")) != nil)
        tools.writingToolsCoordinator(coordinator, willChangeTo: .inactive) {}
        await session.save()
        #expect(String(utf8: try #require(session.document).source.bytes).hasSuffix("end\nmore\n\nNext WORDS here.\n"))
        await hosted.window.deactivate()
    }

    /// A Writing Tools session over a block too long for a commit to take its blank back, after a save, lands each of its
    /// changes on the text it was given: the first change's commit takes the context's blocks back, which its later
    /// offsets count in.
    @Test
    @MainActor
    func writingToolsChangesAfterTheFirstLandOnTheirTextPastWhatACommitTakesBack() async throws {
        let line = String(repeating: "abcd ", count: BlockListEngine.takesWithin / 5 + 1) + "end"
        let hosted = try await HostedWorkspace(files: ["Note.md": line + "\nmore\n\nNext words here and teh rest.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let session = try #require(hosted.window.document?.session)
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: (line as NSString).length))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        block.insertText(" ", replacementRange: block.selectedRange())
        await session.save()
        let tools = list.writingTools
        let coordinator = try #require(list.canvas.writingToolsCoordinator)
        let last = try #require(list.engine.document).content(at: 1).length
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: last))
        tools.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
        let context = try #require(tools.makeContexts(for: .userSelection).first)
        let given = NSMutableString(string: context.attributedString.string)
        for (find, with) in [("words", "WORDS"), ("teh", "the")] {
            let range = given.range(of: find)
            #expect(tools.replace(range, in: context, with: NSAttributedString(string: with)) != nil)
            given.replaceCharacters(in: range, with: with)
        }
        tools.writingToolsCoordinator(coordinator, willChangeTo: .inactive) {}
        await session.save()
        #expect(String(utf8: try #require(session.document).source.bytes).hasSuffix("end\nmore\n\nNext WORDS here and the rest.\n"))
        await hosted.window.deactivate()
    }

    /// Find's Replace All of `target` with `string`, as the find bar hands its matches over (`DocumentText` offsets of
    /// the view's document); a single match as Replace.
    @MainActor
    private static func replaceAll(in list: BlockListView, _ target: String, with string: String) throws {
        let document = try #require(list.engine.document)
        let text = DocumentText(document)
        var ranges: [NSRange] = []
        for leaf in 0..<document.leaves.count {
            let own = text.text(ofLeaf: leaf) as NSString
            var search = NSRange(location: 0, length: own.length)
            while case let found = own.range(of: target, options: [], range: search), found.location != NSNotFound {
                ranges.append(NSRange(location: text.start(ofLeaf: leaf) + found.location, length: found.length))
                search = NSRange(location: NSMaxRange(found), length: own.length - NSMaxRange(found))
            }
        }
        guard ranges.count > 1 else {
            ranges.first.map { list.replaceFound($0, with: string) }
            return
        }
        _ = list.willReplaceFound(ranges)
        for range in ranges.reversed() {
            list.replaceFound(range, with: string)
        }
        list.endReplacingFound()
    }

    /// Where a space typed at a line's end stands, which Markdown can't hold.
    enum BlankState: String, CaseIterable, Sendable {
        /// Not saved yet: the session's document holds it, and the text written from that doesn't.
        case unsaved
        /// Saved: the session's document, re-based on the file, doesn't; the view's still does.
        case saved
        /// Saved, then another block edited: that edit's commit took the blank back into the session's document
        /// (`BlockListEngine.takeModelText(into:)`), which the view's is again.
        case savedThenEdited
    }
}
