import AppKit
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// The view staying on screen as SwiftUI drops the one it made to replace it, which it can as it animates an iPad window
/// to another size class.
extension EditorWindowTests {
    @Test
    func aViewStayingAsItsReplacementGoesTakesCommands() throws {
        let note = ReplacedNote("# One\n\nText.\n\n# Two\n")
        defer { note.close() }
        let kept = note.make()
        note.drop(note.make())
        #expect(note.controller.engine === kept.engine)
        #expect(note.controller.jump(toBlock: note.document.leaves[2].id, near: 2))
        #expect(kept.engine.caretPosition() == DocumentPosition(index: 2, offset: 0))
        #expect(note.controller.insert(.tags))
        #expect(kept.engine.frontMatterHeader != nil)
    }

    @Test
    func theLastViewReplacedTakesOver() {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let (first, second, third) = (note.make(), note.make(), note.make())
        note.drop(third)
        #expect(note.controller.engine === second.engine)
        note.drop(second)
        #expect(note.controller.engine === first.engine)
        note.drop(first)
        #expect(note.controller.engine == nil)
    }

    @Test
    func aViewGoneBeforeItsReplacementTakesNothingBack() {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let (first, second, third) = (note.make(), note.make(), note.make())
        note.drop(second)
        #expect(note.controller.engine === third.engine)
        note.drop(third)
        #expect(note.controller.engine === first.engine)

        let last = note.make()
        note.drop(first)
        #expect(note.controller.engine === last.engine)
        note.drop(last)
        #expect(note.controller.engine == nil)
    }

    @Test
    func aViewTakingOverShowsWhatItsReplacementEdited() {
        let note = ReplacedNote("One.\n\nTwo.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        dropped.engine.placeCaret(at: DocumentPosition(index: 0, offset: 4))
        note.press(#selector(NSResponder.insertNewline(_:)))
        note.type("New.")
        note.drop(dropped)
        kept.engine.placeCaret(at: DocumentPosition(index: 2, offset: 0))
        note.type("X")
        #expect(note.markdown == "One.\n\nNew.\n\nXTwo.\n")
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
    }

    /// Typed before SwiftUI's next update, in the view on screen, which another already replaced.
    @Test(arguments: [true, false])
    func whatIsTypedInAReplacedViewStays(asItStays: Bool) {
        let note = ReplacedNote("One.\n\nTwo.\n")
        defer { note.close() }
        let replaced = note.make()
        let replacement = note.make()
        replaced.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        note.type("A")
        #expect(replacement.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)

        note.drop(asItStays ? replacement : replaced)
        let left = asItStays ? replaced : replacement
        #expect(note.controller.engine === left.engine)
        left.engine.placeCaret(at: DocumentPosition(index: 0, offset: 5))
        note.type("B")
        #expect(note.markdown == "AOne.B\n\nTwo.\n")
        note.controller.undoManager.undo()
        note.controller.undoManager.undo()
        #expect(note.markdown == "One.\n\nTwo.\n")
        #expect(left.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
    }

    @Test
    func undoSurvivesASaveOnceAViewTakesOver() {
        let note = ReplacedNote("One.\n\nTwo.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        dropped.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        note.type("A")
        note.drop(dropped)
        note.save()
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == false)
        note.update(kept)
        note.controller.undoManager.undo()
        #expect(note.markdown == "One.\n\nTwo.\n")
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
    }

    /// SwiftUI's updates skip a view another replaced.
    @Test
    func aViewTakingOverShowsWhatChangedMeanwhile() {
        let note = ReplacedNote("One.\n\n![a](a.png)\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        note.theme = EditorTheme(textSize: 20, accent: Self.accent)
        note.isEditable = false
        note.allowsWritingTools = false
        note.imageDirectory = URL(filePath: "/moved")
        note.allowsRemoteImages = true
        note.showsGoneImages = true
        note.wholeFileBytes = 1_000
        note.reload("Two.\n")
        note.update(kept)
        note.update(dropped)
        #expect(kept.engine.isEditable)
        note.drop(dropped)
        #expect(kept.engine.theme == note.theme)
        #expect(!kept.engine.isEditable)
        #expect(!kept.engine.allowsWritingTools)
        #expect(kept.engine.imageDirectory == note.imageDirectory)
        #expect(kept.engine.allowsRemoteImages)
        #expect(kept.engine.showsGoneImages)
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
        #expect(kept.engine.index.leafCount == 1)
        #expect(!kept.engine.isComplete)
    }

    @Test
    func aViewTakingOverShowsAReloadItsReplacementWasMadeWith() {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        note.reload("Two.\n\nThree.\n")
        note.drop(note.make())
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
    }

    /// As the note locks.
    @Test
    func aViewTakingOverLetsGoOfTextItsReplacementDid() {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        note.lock()
        note.update(dropped)
        note.drop(dropped)
        #expect(kept.engine.document == nil)
        #expect(kept.engine.mounted.isEmpty)
    }

    @Test
    func aViewTakingOverGoesWhereItsReplacementWas() throws {
        let note = ReplacedNote((0..<200).map { "Paragraph \($0).\n" }.joined(separator: "\n"))
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        dropped.engine.scroll(toLeaf: 90, offset: 5)
        note.drop(dropped)
        #expect(kept.engine.topPlace()?.leaf == 90)

        // Then to source mode and back.
        kept.engine.scroll(toLeaf: 40, offset: 5)
        note.drop(kept)
        #expect(note.make().engine.topPlace()?.leaf == 40)
    }

    /// The image is far shorter in the narrowest column, which a view with no size yet lays out in.
    @Test
    func aReplacementNeverSizedLeavesTheViewWhereItIs() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try Self.png(width: 400, height: 900).write(to: folder.url.appendingPathComponent("a.png"))
        let note = ReplacedNote("![a](a.png)\n\n" + (0..<50).map { "Paragraph \($0).\n" }.joined(separator: "\n"))
        defer { note.close() }
        note.imageDirectory = folder.url
        let kept = note.make()
        kept.engine.scroll(toLeaf: 0, offset: 600)
        let place = try #require(kept.engine.topPlace())
        #expect(place.leaf == 0 && place.offset == 600)
        note.drop(note.make(sized: false))
        #expect(kept.engine.topPlace() == place)
    }

    struct CarriedCaret: Sendable, CustomTestStringConvertible {
        let name: String
        let start: DocumentPosition
        let end: DocumentPosition
        let carried: Range<DocumentPosition>

        var testDescription: String { name }
    }

    nonisolated static let carriedCarets = [
        CarriedCaret(
            name: "Caret",
            start: DocumentPosition(index: 1, offset: 2), end: DocumentPosition(index: 1, offset: 2),
            carried: DocumentPosition(index: 1, offset: 2)..<DocumentPosition(index: 1, offset: 2)
        ),
        CarriedCaret(
            name: "Selection",
            start: DocumentPosition(index: 1, offset: 1), end: DocumentPosition(index: 1, offset: 3),
            carried: DocumentPosition(index: 1, offset: 1)..<DocumentPosition(index: 1, offset: 3)
        ),
        CarriedCaret(
            name: "Selection across blocks",
            start: DocumentPosition(index: 1, offset: 1), end: DocumentPosition(index: 2, offset: 3),
            carried: DocumentPosition(index: 1, offset: 1)..<DocumentPosition(index: 1, offset: 1)
        )
    ]

    enum OwnCaret: CaseIterable {
        case none, caret, selectionAcrossBlocks
    }

    /// `own`: what the view staying had before.
    @Test(arguments: carriedCarets, OwnCaret.allCases)
    func aViewTakingOverTakesTheCaret(_ caret: CarriedCaret, own: OwnCaret) async throws {
        let note = ReplacedNote("One.\n\nTwo.\n\nThree.\n")
        defer { note.close() }
        let kept = note.make()
        if own != .none {
            kept.engine.placeCaret(at: DocumentPosition(index: 0, offset: 1))
        }
        if own == .selectionAcrossBlocks {
            kept.engine.select(anchor: DocumentPosition(index: 0, offset: 1), focus: DocumentPosition(index: 1, offset: 2))
        }
        let dropped = note.make()
        dropped.engine.placeCaret(at: caret.start)
        if caret.start != caret.end {
            dropped.engine.select(anchor: caret.start, focus: caret.end)
        }
        note.drop(dropped)
        await Self.nextTurns()
        #expect(kept.engine.documentHasKeyboard)
        let range = try #require(kept.engine.selectedRange())
        #expect(range.start..<range.end == caret.carried)
    }

    /// Asked for as the replacement was made, which went before it was in the window to take it.
    @Test(arguments: [true, false])
    func aViewTakingOverTakesTheCaretAskedFor(withFocus: Bool) {
        let note = ReplacedNote("One.\n\nTwo.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make(inWindow: false)
        let caret = DocumentPosition(index: 1, offset: 2)
        if withFocus {
            note.controller.focus(at: caret)
        } else {
            note.controller.placeCaret(at: caret)
        }
        #expect(kept.engine.caretPosition() == nil)
        note.drop(dropped)
        #expect(kept.engine.caretPosition() == caret)
    }

    enum LastEdit: CaseIterable {
        case typed, typedAndSaved, typedOnceReplaced, composedAsItIsReplaced
    }

    @Test(arguments: LastEdit.allCases)
    func aViewTakingOverKeepsWhatIsSelectedInIt(after edit: LastEdit) async throws {
        let note = ReplacedNote("One.\n\nTwo.\n")
        defer { note.close() }
        let kept = note.make()
        kept.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        let dropped: ReplacedNote.Shown
        switch edit {
        case .typed, .typedAndSaved:
            note.type("A")
            if edit == .typedAndSaved {
                note.save()
            }
            dropped = note.make()
        case .typedOnceReplaced:
            dropped = note.make()
            note.type("A")
        case .composedAsItIsReplaced:
            try note.compose("か")
            dropped = note.make()
        }
        kept.engine.select(anchor: DocumentPosition(index: 0, offset: 1), focus: DocumentPosition(index: 1, offset: 3))
        note.drop(dropped)
        await Self.nextTurns()
        let range = try #require(kept.engine.selectedRange())
        #expect(range.start == DocumentPosition(index: 0, offset: 1))
        #expect(range.end == DocumentPosition(index: 1, offset: 3))
    }

    /// Read a turn later, as the app does.
    @Test
    func aViewTakingOverWithTheKeyboardSaysSo() async {
        let note = ReplacedNote("One.\n\n| A |\n| - |\n| B |\n")
        defer { note.close() }
        let kept = note.make()
        kept.engine.placeCaret(at: DocumentPosition(index: 1, offset: 0))
        let dropped = note.make()
        await Self.nextTurns()
        let controller = note.controller
        var (keyboard, isInTable): (EditorKeyboard?, Bool) = (nil, false)
        controller.onViewReturn = { Task { keyboard = controller.keyboard } }
        controller.onSelectionChange = { Task { isInTable = controller.selectionIsInTable() } }
        note.drop(dropped)
        await Self.nextTurns()
        #expect(keyboard == .text)
        #expect(isInTable)
    }

    @Test
    func aViewTakingOverLeavesAFieldTheKeyboard() async {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        dropped.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        note.window.contentView?.addSubview(field)
        #expect(note.window.makeFirstResponder(field))
        note.drop(dropped)
        await Self.nextTurns()
        #expect(field.currentEditor() != nil)
        #expect(!kept.engine.documentHasKeyboard)
    }

    /// As when the note closes.
    @Test
    func aViewGoingWithItsReplacementTakesNoCaret() async {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        let dropped = note.make()
        dropped.engine.placeCaret(at: DocumentPosition(index: 0, offset: 2))
        note.drop(dropped)
        #expect(!kept.engine.documentHasKeyboard)
        note.controller.detach(kept.engine)
        await Self.nextTurns()
        #expect(!kept.engine.documentHasKeyboard)
        #expect(note.controller.engine == nil)
    }

    @Test
    func aCompositionLandsInTheViewThatTookOver() throws {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        note.drop(note.make())
        kept.engine.placeCaret(at: DocumentPosition(index: 0, offset: 4))
        try note.compose("か")
        #expect(note.controller.isComposing)
        note.controller.finishComposition()
        #expect(note.markdown == "One.か\n")
    }

    /// The setting that changed renders the block being composed in again.
    @Test(arguments: [false, true])
    func aCompositionOpenAsAViewTakesOverKeepsItsText(saved: Bool) throws {
        let note = ReplacedNote("One.\n")
        defer { note.close() }
        let kept = note.make()
        kept.engine.placeCaret(at: DocumentPosition(index: 0, offset: 4))
        note.type("A")
        if saved {
            note.save()
        }
        let dropped = note.make()
        try note.compose("か")
        note.theme = EditorTheme(textSize: 20, accent: Self.accent)
        note.update(dropped)
        note.drop(dropped)
        note.controller.finishComposition()
        #expect(note.markdown == "One.Aか\n")
        #expect(kept.engine.document?.leaves.isIdentical(to: note.document.leaves) == true)
    }

    private static func nextTurns() async {
        for _ in 0..<5 {
            await Task.yield()
        }
    }
}
