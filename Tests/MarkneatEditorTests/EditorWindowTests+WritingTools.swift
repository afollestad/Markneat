import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// Writing Tools over the rendered document, driven through the coordinator's delegate as the system drives it: the
/// context it reads, its changes across blocks (streamed, with offsets shifting as text grows), code left alone, and a
/// session undoing as one step.
extension EditorWindowTests {
    static let rewriteMarkdown = "One para here.\n\nTwo para here.\n\n```\ncode stays\n```\n\nThree para here.\n"

    /// Writing Tools as it streams a session: its view of the context's text, which each change updates.
    @MainActor
    final class Rewriter {
        let session: WritingToolsSession
        let coordinator: NSWritingToolsCoordinator
        let context: NSWritingToolsCoordinator.Context
        private(set) var text: String

        init(_ editing: Editing, scope: NSWritingToolsCoordinator.ContextScope = .fullDocument) throws {
            session = editing.list.writingTools
            coordinator = try #require(editing.list.canvas.writingToolsCoordinator)
            session.writingToolsCoordinator(coordinator, willChangeTo: .interactiveResting) {}
            context = try #require(session.makeContexts(for: scope).first)
            text = context.attributedString.string
        }

        /// Replaces the first `old` in the context's text with `new`, returning whether the view took it.
        @discardableResult
        func replace(_ old: String, with new: String) -> Bool {
            let range = (text as NSString).range(of: old)
            guard session.replace(range, in: context, with: NSAttributedString(string: new)) != nil else {
                return false
            }
            text = (text as NSString).replacingCharacters(in: range, with: new)
            return true
        }

        func finish() {
            session.writingToolsCoordinator(coordinator, willChangeTo: .inactive) {}
        }
    }

    /// The context is the whole blocks the selection touches, joined as the document's text joins them, with the
    /// selection as its range and code excluded.
    @Test
    func writingToolsReadsTheSelectedBlocks() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 3, offset: 5))
        let context = try #require(editing.list.writingTools.makeContexts(for: .userSelection).first)
        let string = context.attributedString.string
        #expect(string == "One para here.\nTwo para here.\ncode stays\nThree para here.")
        #expect(context.range == NSRange(location: 4, length: (string as NSString).range(of: "Three").location + 5 - 4))
        let code = (string as NSString).range(of: "code stays")
        #expect(context.attributedString.attribute(.writingToolsExclusion, at: code.location, effectiveRange: nil) as? Bool == true)
        #expect(context.attributedString.attribute(.writingToolsExclusion, at: 0, effectiveRange: nil) == nil)
    }

    /// A rewrite of three paragraphs, streamed one change at a time, leaves the code between them alone and undoes as
    /// one step, back to the exact bytes; redo puts it back.
    @Test
    func aRewriteAcrossParagraphsUndoesAsOneStep() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("One para", with: "The first paragraph"))
        #expect(rewriter.replace("Two para", with: "The second one"))
        #expect(rewriter.replace("Three para", with: "And the third"))
        rewriter.finish()
        let rewritten = "The first paragraph here.\n\nThe second one here.\n\n```\ncode stays\n```\n\nAnd the third here.\n"
        #expect(editing.markdown == rewritten)
        #expect(editing.controller.undoManager.undoActionName == "Writing Tools")
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.rewriteMarkdown)
        editing.controller.undoManager.redo()
        #expect(editing.markdown == rewritten)
    }

    /// With nothing else to undo, and a step to redo, which the session's change ends.
    @Test
    func aSessionUnderWayCanBeUndone() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        editing.type("X")
        editing.list.undo()
        let undo = NSMenuItem(title: "", action: #selector(TextBlockView.undo(_:)), keyEquivalent: "")
        let redo = NSMenuItem(title: "", action: #selector(TextBlockView.redo(_:)), keyEquivalent: "")
        let rewriter = try Rewriter(editing)
        #expect(editing.list.validateUndo(undo) == false && editing.list.validateUndo(redo) == true)

        #expect(rewriter.replace("One para", with: "The first paragraph"))
        #expect(editing.list.validateUndo(undo) == true && undo.title == "Undo Writing Tools")
        #expect(editing.list.validateUndo(redo) == false)
        editing.list.undo()
        #expect(editing.markdown == Self.rewriteMarkdown)
        #expect(editing.list.validateUndo(undo) == false && undo.title == "Undo")
    }

    /// A change into code is refused, and the document stays as it was.
    @Test
    func writingToolsLeavesCodeAlone() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(!rewriter.replace("here.\ncode", with: "here. Code"))
        #expect(!rewriter.replace("stays", with: "goes"))
        rewriter.finish()
        #expect(editing.markdown == Self.rewriteMarkdown)
        #expect(!editing.controller.undoManager.canUndo)
    }

    /// The break between two blocks is Writing Tools' to leave alone: a change that drops one (as Writing Tools drops the
    /// break ending a paragraph it rewrites) is refused, rather than joining the paragraphs.
    @Test
    func breaksBetweenBlocksStay() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        let separator = (rewriter.text as NSString).range(of: "\nTwo").location
        #expect(rewriter.context.attributedString.attribute(.writingToolsExclusion, at: separator, effectiveRange: nil) as? Bool == true)
        #expect(!rewriter.replace("here.\nTwo", with: "here. Two"))
        rewriter.finish()
        #expect(editing.markdown == Self.rewriteMarkdown)
    }

    /// An image in a paragraph is Writing Tools' to leave alone too, so a rewrite around it keeps it an image.
    @Test
    func aRewriteKeepsAnInlineImage() throws {
        let editing = Editing("See ![a cat](cat.png) here.\n\nNext.\n")
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        let image = (rewriter.text as NSString).range(of: "\u{FFFC}").location
        #expect(rewriter.context.attributedString.attribute(.writingToolsExclusion, at: image, effectiveRange: nil) as? Bool == true)
        #expect(rewriter.replace("See \u{FFFC} here.", with: "Look at \u{FFFC} there."))
        #expect(!rewriter.replace("\u{FFFC}", with: "a cat"))
        rewriter.finish()
        #expect(editing.markdown == "Look at ![a cat](cat.png) there.\n\nNext.\n")
    }

    /// A paragraph added mid-stream splits its block, and the next change still lands where Writing Tools means it.
    @Test
    func aParagraphAddedMidStreamKeepsLaterOffsets() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("Two para here.", with: "Two para.\nAn added one."))
        #expect(rewriter.replace("Three para", with: "Third"))
        rewriter.finish()
        #expect(editing.markdown == "One para here.\n\nTwo para.\n\nAn added one.\n\n```\ncode stays\n```\n\nThird here.\n")
        let text = DocumentText(editing.document)
        #expect(text.string(in: 0..<text.length) == rewriter.text + "\n")
    }

    /// Typing during a session makes what Writing Tools changed a step of its own, before the typing's.
    @Test
    func typingEndsASession() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("One para", with: "First"))
        editing.place(3, 0)
        editing.type("Now ")
        #expect(editing.markdown.hasPrefix("First here.\n"))
        #expect(editing.markdown.hasSuffix("Now Three para here.\n"))
        // Ended: a change it sends now is its own step.
        #expect(rewriter.session.state == .inactive)
        editing.controller.undoManager.undo()
        #expect(editing.markdown.hasSuffix("\nThree para here.\n") && editing.markdown.hasPrefix("First here.\n"))
        editing.controller.undoManager.undo()
        #expect(editing.markdown == Self.rewriteMarkdown)
    }

    /// Text an assistive app or a service puts in during a session makes what Writing Tools changed a step of its own,
    /// as typing does.
    @Test
    func insertedTextEndsASession() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("One para", with: "First"))
        editing.place(3, 0)
        editing.list.canvas.setAccessibilitySelectedText("Now ")
        #expect(editing.markdown.hasPrefix("First here.\n") && editing.markdown.hasSuffix("Now Three para here.\n"))
        editing.controller.undoManager.undo()
        #expect(editing.markdown.hasSuffix("\nThree para here.\n") && editing.markdown.hasPrefix("First here.\n"))
    }

    /// The blocks a session changed, followed through each change, however it moves the blocks after it.
    @Test
    func aSessionsChangedBlocksAddUp() {
        // A change in blocks 5 to 6, after one in 2 to 3, that added a block.
        #expect(WritingToolsSession.union(2..<4, 5..<6, delta: 1) == 2..<7)
        // One before the known blocks, removing one, moves them up.
        #expect(WritingToolsSession.union(5..<7, 1..<3, delta: -1) == 1..<6)
        // One inside them.
        #expect(WritingToolsSession.union(2..<8, 3..<4, delta: 2) == 2..<10)
    }

    /// A paragraph the parser measured otherwise than it reads (as its parse-time estimate can, until the block is
    /// shown) is left alone whole, rather than marked at offsets that don't fit its text.
    @Test
    func aMismeasuredParagraphIsLeftAlone() throws {
        let filler = (0..<120).map { "Paragraph \($0) with some words." }.joined(separator: "\n\n")
        let editing = Editing(filler + "\n\nA cat ![cat](cat.png) here\n\nNext one.\n")
        defer { editing.close() }
        let leaf = 120
        #expect(editing.list.engine.mounted.values.allSatisfy { $0.leaf != leaf })
        // Counted two short, its image's span runs past where its text ends.
        var document = editing.document
        var measured = document.leaves[leaf]
        measured.summary.displayLength -= 2
        document.leaves[leaf] = measured
        editing.list.setDocument(document)
        let rewriter = try Rewriter(editing)
        let start = DocumentText(editing.document).start(ofLeaf: leaf)
        let attribute = rewriter.context.attributedString.attribute(.writingToolsExclusion, at: start, effectiveRange: nil)
        #expect(attribute as? Bool == true)
        #expect(rewriter.replace("Next one.", with: "The next one."))
        rewriter.finish()
        #expect(editing.markdown.contains("\n\nThe next one.\n"))
    }

    /// Once a session ends, an edit of the person's own leaves its contexts stale: a change from the panel then is refused.
    @Test
    func anEditAfterASessionRefusesItsLateChanges() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        rewriter.finish()
        editing.place(1, 0)
        editing.type("Now ")
        #expect(!rewriter.replace("One para", with: "First"))
        #expect(editing.markdown.hasPrefix("One para here.\n\nNow Two"))
    }

    /// Locked while a rewrite is under way: what it changed so far is its own undo step, and it reads and changes no more.
    @Test
    func aDocumentLockedMidSessionTakesNoMoreWritingTools() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let engine = editing.list.engine
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("One para", with: "First"))

        engine.allowsWritingTools = false
        #expect(rewriter.coordinator.preferredBehavior == .none)
        #expect(!rewriter.replace("Two para", with: "Second"))
        #expect(rewriter.session.makeContexts(for: .fullDocument).isEmpty)
        #expect(editing.controller.undoManager.undoActionName == "Writing Tools")
        let item = NSMenuItem(title: "", action: #selector(NSResponder.showWritingTools(_:)), keyEquivalent: "")
        #expect(!editing.list.canvas.validateUserInterfaceItem(item))
        let menu = NSMenu()
        editing.list.addWritingToolsItems(to: menu)
        #expect(menu.items.isEmpty)

        engine.allowsWritingTools = true
        #expect(rewriter.coordinator.preferredBehavior == .complete)
    }

    /// Source mode's view, the front matter header's fields, and the link card's have Writing Tools of their own.
    @Test(arguments: [true, false])
    func eachFieldFollowsWhetherWritingToolsMayRead(allowed: Bool) throws {
        let controller = SourceEditorController()
        controller.load("Body.\n")
        let window = Self.host(controller, allowsWritingTools: allowed)
        defer { window.close() }
        #expect(controller.textView?.writingToolsBehavior == (allowed ? .default : NSWritingToolsBehavior.none))

        let editing = Editing(Self.fielded)
        defer { editing.close() }
        editing.list.engine.allowsWritingTools = allowed
        let field = try #require(try Self.host(editing).field(for: try Self.valueInput(editing, "title")))
        #expect(field.allowsWritingTools == allowed)

        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 0), focus: DocumentPosition(index: 1, offset: 4))
        editing.list.engine.editLink()
        try editing.focusLinkCard()
        let card = try #require(editing.list.engine.linkCard?.overlay as? NSView)
        #expect(Editing.textFields(in: card).allSatisfy { $0.allowsWritingTools == allowed })
    }

    @Test
    func aFieldBeingEditedAsTheNoteLocksLosesWritingTools() throws {
        let editing = Editing(Self.fielded)
        defer { editing.close() }
        let engine = editing.list.engine
        let field = try #require(try Self.host(editing).field(for: try Self.valueInput(editing, "title")))
        editing.window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(editor.writingToolsBehavior != NSWritingToolsBehavior.none)

        engine.allowsWritingTools = false
        try Self.host(editing).layoutSubtreeIfNeeded()
        #expect(field.currentEditor() === editor)
        #expect(editor.writingToolsBehavior == NSWritingToolsBehavior.none)
    }

    @Test
    func aLinkCardOpenAsTheNoteLocksGivesTheKeyboardBack() async throws {
        let editing = Editing("Body text.\n")
        defer { editing.close() }
        let engine = editing.list.engine
        engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 4))
        engine.editLink()
        try editing.focusLinkCard()
        engine.allowsWritingTools = false
        await Task { @MainActor in }.value
        #expect(engine.linkCard == nil)
        #expect(editing.focused?.selectedRange() == NSRange(location: 0, length: 4))
    }

    @Test
    func aLinkCardOpenAsTheNoteLocksGoesWithAViewGoneAtOnce() async throws {
        weak var engine: BlockListEngine?
        try autoreleasepool {
            let editing = Editing("Body text.\n")
            defer { editing.close() }
            engine = editing.list.engine
            editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 4))
            editing.list.engine.editLink()
            try editing.focusLinkCard()
            editing.list.engine.allowsWritingTools = false
        }
        #expect(engine == nil)
        await Task { @MainActor in }.value
    }

    @Test
    func aCompositionOpenAsTheNoteLocksKeepsItsText() {
        let editing = Editing("One\n")
        defer { editing.close() }
        editing.list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 3))
        editing.focused?.setMarkedText(
            "k", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)
        )

        editing.list.engine.allowsWritingTools = false
        #expect(editing.markdown == "Onek\n")
    }

    /// System UI for the selection (Writing Tools' panel) goes beside its lines, not the middle of the canvas.
    @Test
    func systemUIGoesBesideTheSelection() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let canvas = editing.list.canvas
        let paragraph = try #require(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 1)]?.view.textBlock)
        editing.list.engine.select(anchor: DocumentPosition(index: 1, offset: 4), focus: DocumentPosition(index: 1, offset: 8))
        let anchor = canvas.selectionAnchorRect
        #expect(!anchor.isEmpty && paragraph.frameInList.insetBy(dx: -1, dy: -1).contains(anchor))
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 3, offset: 5))
        #expect(canvas.selectionAnchorRect.height > paragraph.frameInList.height * 2)
    }

    /// The panel's Replace comes back as Services text: the document's requestor takes it over the selection, whichever
    /// view has the keyboard, and the selected text goes out.
    @Test
    func servicesTextReplacesTheSelection() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let list = editing.list
        list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 3))
        let view = try #require(editing.focused)
        let requestor = try #require(view.validRequestor(forSendType: .rtf, returnType: .rtf) as? BlockListCanvas)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.services"))
        defer { pasteboard.releaseGlobally() }
        #expect(requestor.writeSelection(to: pasteboard, types: [.string, .rtf]))
        #expect(pasteboard.string(forType: .string) == "One")
        pasteboard.clearContents()
        pasteboard.setString("Uno", forType: .string)
        #expect(requestor.readSelection(from: pasteboard))
        #expect(editing.markdown.hasPrefix("Uno para here."))
        // Over a selection with code in it, the text goes in as typed over the selection: code and all go.
        list.engine.select(anchor: DocumentPosition(index: 1, offset: 4), focus: DocumentPosition(index: 3, offset: 5))
        pasteboard.clearContents()
        pasteboard.setString("summed up", forType: .string)
        #expect(requestor.readSelection(from: pasteboard))
        #expect(editing.markdown == "Uno para here.\n\nTwo summed up para here.\n")
    }

    /// A service reads an image as its Markdown and a hard break as a line feed, never the characters standing in for
    /// them, so text it sends back keeps the image.
    @Test
    func servicesReadImagesAsMarkdown() throws {
        let editing = Editing("See ![cat](cat.png) here\\\nand there.\n")
        defer { editing.close() }
        let length = editing.text(0).utf16.count
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: length))
        #expect(editing.list.servicesText() == "See ![cat](cat.png) here\nand there.")
    }
}
