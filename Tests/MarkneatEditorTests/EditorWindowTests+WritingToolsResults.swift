import AppKit
import MarkneatKit
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// What Writing Tools and Services hand back, as it goes in: plain text that keeps the styles of the words it keeps, no
/// step for a change that changes nothing, a session a reload ends, and Services text read and taken whole.
extension EditorWindowTests {
    /// A paragraph rewritten whole through Writing Tools keeps its links and emphasis on the words that come back, and
    /// a proofreading fix of a styled word's punctuation (as Proofread sends it, the word and the mark) keeps the style.
    @Test
    func aRewriteThroughWritingToolsKeepsStyles() throws {
        let editing = Editing("This is **very important** and *nice*, see [the docs](https://x.com).\n\nNext.\n")
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("nice,", with: "nice;"))
        #expect(editing.markdown == "This is **very important** and *nice*; see [the docs](https://x.com).\n\nNext.\n")
        let rewrite = "This is really very important and quite nice; read the docs."
        #expect(rewriter.replace("This is very important and nice; see the docs.", with: rewrite))
        rewriter.finish()
        #expect(editing.markdown == "This is really **very important** and quite *nice*; read [the docs](https://x.com).\n\nNext.\n")
    }

    /// A change to the same text (nothing for nothing) commits nothing: alone, it leaves no step, and beside a change
    /// to a later block, the session's step spans that block alone.
    @Test
    func aChangeToTheSameTextCommitsNothing() throws {
        let editing = Editing("A\n\nB\n\nC\n\nD\n")
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        let session = editing.list.writingTools
        #expect(session.replace(NSRange(location: 2, length: 0), in: rewriter.context, with: NSAttributedString()) != nil)
        #expect(rewriter.replace("B", with: "B"))
        #expect(session.changed == nil)
        #expect(rewriter.replace("D", with: "Dee"))
        #expect(session.changed == 3..<4)
        rewriter.finish()
        editing.controller.undoManager.undo()
        #expect(editing.markdown == "A\n\nB\n\nC\n\nD\n")
        let alone = Editing("A\n\nB\n")
        defer { alone.close() }
        let nothing = try Rewriter(alone)
        #expect(nothing.replace("A", with: "A"))
        nothing.finish()
        #expect(!alone.controller.undoManager.canUndo)
    }

    /// Text composed otherwise than what it replaces (`é` for `e` and its accent) is a change, not the same text: it goes
    /// in, so the text is as long as Writing Tools counts it, and its later changes land where it means them.
    @Test
    func textComposedOtherwiseGoesIn() throws {
        let editing = Editing("Cafe\u{301} here.\n\nNext.\n")
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        #expect(rewriter.replace("Cafe\u{301}", with: "Caf\u{E9}"))
        #expect(rewriter.replace("Next", with: "Then"))
        rewriter.finish()
        #expect(Array(editing.markdown.utf16) == Array("Caf\u{E9} here.\n\nThen.\n".utf16))
    }

    /// A reload landing as a change goes in (an input method turning the run loop as the keyboard moves) ends the
    /// session: no step, made against the blocks before it, puts them back over the reload, and edits after it undo.
    @Test
    func aReloadDuringAChangeEndsTheSession() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        let rewriter = try Rewriter(editing)
        let reloaded = MarkdownParser.parse(SourceBuffer("Changed on disk.\n"))
        let controller = editing.controller
        controller.onEdit = {
            controller.onEdit = nil
            controller.show(reloaded, generation: 7)
        }
        #expect(!rewriter.replace("One para", with: "The first"))
        rewriter.finish()
        #expect(editing.markdown == "Changed on disk.\n")
        #expect(!controller.undoManager.canUndo)
        editing.place(0, 0)
        editing.type("Now ")
        #expect(editing.markdown == "Now Changed on disk.\n")
        controller.undoManager.undo()
        #expect(editing.markdown == "Changed on disk.\n")
    }

    /// Text a service sends back ending with a line break the selection didn't end with goes in without it, rather
    /// than starting a block; over a selection that took the break after a block, the break is the one replaced, and
    /// text without one doesn't join the next block on; at a caret, the text goes in as sent.
    @Test
    func aServicesLineBreakAtTheEndStartsNoBlock() throws {
        let editing = Editing("One para here.\n\nTwo para here.\n")
        defer { editing.close() }
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.services.break"))
        defer { pasteboard.releaseGlobally() }
        func sendBack(_ string: String, sending: Bool = true) throws -> Bool {
            // Whichever view has the keyboard: the block's, or the canvas over a selection across blocks. At a caret, a
            // service sends nothing, only puts text in.
            let responder = try #require(editing.window.firstResponder)
            let requestor = try #require(responder.validRequestor(forSendType: sending ? .string : nil, returnType: .string) as? BlockListCanvas)
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
            return requestor.readSelection(from: pasteboard)
        }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 14))
        #expect(try sendBack("The first one.\n"))
        #expect(editing.markdown == "The first one.\n\nTwo para here.\n")
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        #expect(editing.list.servicesText() == "The first one.\n")
        #expect(try sendBack("Uno.\r\n"))
        #expect(editing.markdown == "Uno.\n\nTwo para here.\n")
        // Without one there, the next block isn't joined on.
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        #expect(try sendBack("One."))
        #expect(editing.markdown == "One.\n\nTwo para here.\n")
        // Put in at a caret, the text keeps its line break.
        editing.place(1, 0)
        #expect(try sendBack("Line\n", sending: false))
        #expect(editing.markdown == "One.\n\nLine\n\nTwo para here.\n")
    }

    /// What a service sends back over other selections: a hard break ending the selection (sent as a line feed) stays;
    /// lines over a selection taking the break before an item leave the item as it was; over whole blocks, the last an
    /// empty item, text without a break replaces them all; over rendered HTML or code, it goes in as sent.
    @Test
    func servicesTextOverOtherSelectionsKeepsItsBlocks() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.services.others"))
        defer { pasteboard.releaseGlobally() }
        func sendBack(_ string: String, in editing: Editing) throws -> Bool {
            let canvas = try #require(editing.window.firstResponder?.validRequestor(forSendType: .string, returnType: .string) as? BlockListCanvas)
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
            return canvas.readSelection(from: pasteboard)
        }
        let lines = Editing("line one\\\nline two\n")
        defer { lines.close() }
        lines.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 9))
        #expect(lines.list.servicesText() == "line one\n")
        #expect(try sendBack("Line one.", in: lines))
        #expect(lines.markdown == "Line one.\\\nline two\n")
        // Lines over a selection taking the break before an item: the item, and the break, stay as they are.
        let item = Editing("Intro here.\n\n- Item one\n")
        defer { item.close() }
        item.list.engine.select(anchor: DocumentPosition(index: 0, offset: 6), focus: DocumentPosition(index: 1, offset: 0))
        #expect(try sendBack("now.\nAnd more.", in: item))
        #expect(item.markdown == "Intro now.\n\nAnd more.\n\n- Item one\n")
        let blocks = Editing("Para here.\n\n- \n")
        defer { blocks.close() }
        blocks.list.engine.selectBlocks(BlockSelection(anchor: 0, focus: 1))
        #expect(try sendBack("Summary.", in: blocks))
        #expect(blocks.markdown == "Summary.\n")
        // A text selection ending at the empty item's start (its end too) takes it as well.
        let toEmpty = Editing("Para here.\n\n- \n")
        defer { toEmpty.close() }
        toEmpty.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        #expect(try sendBack("Summary.", in: toEmpty))
        #expect(toEmpty.markdown == "Summary.\n")
        let html = Editing("One para here.\n\n<div align=\"center\">\n<b>Badges</b>\n</div>\n")
        defer { html.close() }
        html.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        #expect(try sendBack("Summary.", in: html))
        #expect(html.markdown == "Summary.\n\n<div align=\"center\">\n<b>Badges</b>\n</div>\n")
        let code = Editing("```\nalpha beta\n```\n\nSee [docs](https://x.com).\n")
        defer { code.close() }
        code.list.engine.select(anchor: DocumentPosition(index: 0, offset: 5), focus: DocumentPosition(index: 1, offset: 0))
        #expect(try sendBack(" BETA", in: code))
        #expect(code.markdown == "```\nalpha BETA\n```\n\nSee [docs](https://x.com).\n")
    }

    /// Over a selection ending at the start of a paragraph too long to show styled (taken whole or not at all, but
    /// typed into), text a service sends back with its line break replaces the break before it, line for block: the long
    /// paragraph isn't joined on, and stays as it was.
    @Test
    func aServicesBreakBeforeALongParagraphStays() throws {
        let long = String(repeating: "word ", count: BlockRenderer.paragraphSegmentThreshold / 5 + 100) + "end."
        let editing = Editing("Short.\n\n" + long + "\n")
        defer { editing.close() }
        #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 1, offset: 0))
        let canvas = try #require(editing.window.firstResponder?.validRequestor(forSendType: .string, returnType: .string) as? BlockListCanvas)
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("markneat.tests.services.long"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("Brief.\n", forType: .string)
        #expect(canvas.readSelection(from: pasteboard))
        #expect(editing.markdown == "Brief.\n\n" + long + "\n")
        #expect(editing.list.engine.segmented[editing.document.leaves[1].id] != nil)
    }

    /// A service reads a long paragraph's image, and a paragraph with a reference to a defined footnote, as their
    /// Markdown, whole: never the image's character, nor text cut short.
    @Test
    func servicesReadLongAndFootnotedBlocksWhole() {
        let long = Editing("See ![cat](cat.png) " + String(repeating: "word ", count: 7_000) + "end.\n")
        defer { long.close() }
        #expect(DocumentText(long.document).units(ofLeaf: 0).count > LeafTextCache.threshold)
        long.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: 10))
        #expect(long.list.servicesText() == "See ![cat](cat.png) word")
        let footnoted = Editing("See [^n] here with ![cat](cat.png) end.\n\n[^n]: Note.\n")
        defer { footnoted.close() }
        let length = footnoted.text(0).utf16.count
        footnoted.list.engine.select(anchor: DocumentPosition(index: 0, offset: 0), focus: DocumentPosition(index: 0, offset: length))
        #expect(footnoted.list.servicesText() == "See [^n] here with ![cat](cat.png) end.")
    }

    /// What an animation removes hides in place, drawn as it shows for its image, and shows again as it finishes.
    @Test
    func anAnimationHidesItsTextUntilItFinishes() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        let rewriter = try Rewriter(editing)
        let (session, coordinator, context) = (rewriter.session, rewriter.coordinator, rewriter.context)
        let range = NSRange(location: 0, length: 8)
        let layoutManager = try #require(editing.list.engine.mounted[0]?.view.textBlock.layoutManager)
        let color = { layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: 2, effectiveRange: nil) as? NSColor }

        session.writingToolsCoordinator(coordinator, prepareFor: .remove, for: range, in: context) {}
        #expect(color() == .clear)
        var previews: [NSTextPreview]?
        session.writingToolsCoordinator(coordinator, requestsPreviewFor: .remove, of: range, in: context) { previews = $0 }
        let pixels = try #require(previews?.first?.previewImage.dataProvider?.data as Data?)
        #expect(pixels.contains { $0 != 0 })
        #expect(color() == .clear)
        session.writingToolsCoordinator(coordinator, finish: .remove, for: range, in: context) {}
        #expect(color() == nil)
    }

    /// Overlapping animations finish in any order: text shows again only once none hides it.
    @Test
    func overlappingAnimationsShowTextOnlyOnceBothFinish() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        let rewriter = try Rewriter(editing)
        let (session, coordinator, context) = (rewriter.session, rewriter.coordinator, rewriter.context)
        let layoutManager = try #require(editing.list.engine.mounted[0]?.view.textBlock.layoutManager)
        let color = { (index: Int) in layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor }

        session.writingToolsCoordinator(coordinator, prepareFor: .remove, for: NSRange(location: 0, length: 8), in: context) {}
        session.writingToolsCoordinator(coordinator, prepareFor: .insert, for: NSRange(location: 4, length: 8), in: context) {}
        session.writingToolsCoordinator(coordinator, finish: .remove, for: NSRange(location: 0, length: 8), in: context) {}
        #expect(color(2) == nil)
        #expect(color(6) == .clear)
        session.writingToolsCoordinator(coordinator, finish: .insert, for: NSRange(location: 4, length: 8), in: context) {}
        #expect(color(6) == nil)
    }

    /// A run hidden before Writing Tools shortened its text is in the old text's offsets: the next animation leaves the
    /// text after the change showing.
    @Test
    func aChangeEndsTheHidingOfTheTextBeforeIt() throws {
        let editing = Editing(Self.rewriteMarkdown)
        defer { editing.close() }
        editing.place(0, 0)
        let rewriter = try Rewriter(editing)
        let (session, coordinator, context) = (rewriter.session, rewriter.coordinator, rewriter.context)

        session.writingToolsCoordinator(coordinator, prepareFor: .remove, for: NSRange(location: 0, length: 8), in: context) {}
        #expect(rewriter.replace("One para", with: "A"))
        session.writingToolsCoordinator(coordinator, prepareFor: .insert, for: NSRange(location: 0, length: 1), in: context) {}
        let layoutManager = try #require(editing.list.engine.mounted[0]?.view.textBlock.layoutManager)
        #expect(layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) as? NSColor == .clear)
        #expect(layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: 3, effectiveRange: nil) == nil)
    }
}
