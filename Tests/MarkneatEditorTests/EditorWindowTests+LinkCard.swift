import AppKit
import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore

/// A link's card and the keyboard: a click shows it leaving the keyboard in the text, ⌘K gives it the keyboard, and
/// its block stays while it shows.
extension EditorWindowTests {
    /// Shown by a click, the card leaves the keys to the text: typing edits the link's text, Esc and Return are the
    /// text's, and the card goes once the caret leaves the link.
    @Test
    func aClickedLinksCardLeavesTheKeyboardInTheText() throws {
        let editing = Editing("See [the docs](https://a.example) here.\n")
        defer { editing.close() }
        try editing.clickText(0, 6)
        #expect(editing.list.engine.isLinkCardPassive)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
        editing.type("x")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.markdown == "See [thxe docs](https://a.example) here.\n")

        // The caret moved within the link keeps the card; Esc then takes it away, the caret staying where it is now.
        try editing.clickText(0, 6)
        editing.press(#selector(NSResponder.moveRight(_:)))
        #expect(editing.list.engine.linkCard != nil)
        try editing.settleLinkCard()
        try editing.key(53, "\u{1b}")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.list.engine.blockSelection == nil)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 7))

        try editing.clickText(0, 6)
        editing.press(#selector(NSResponder.moveToBeginningOfLine(_:)))
        #expect(editing.list.engine.linkCard == nil)

        // Return splits the paragraph, rather than pressing the card's Done.
        try editing.clickText(0, 6)
        (editing.list.engine.linkCard?.overlay as? NSView)?.layoutSubtreeIfNeeded()
        try editing.key(36, "\r")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.document.leaves.count == 2)
    }

    /// ⌘K gives the card's address field the keyboard: Esc cancels, putting the caret back where it was, and Return
    /// applies what's typed in it, the card taking itself away in its own button's action.
    @Test
    func theLinkCardTakesReturnAndEscInItsFields() throws {
        let editing = Editing("See [the docs](https://a.example) here.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.list.engine.editLink()
        try editing.settleLinkCard()
        #expect(editing.list.engine.linkCardHasKeyboard)
        try editing.key(53, "\u{1b}")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))

        editing.list.engine.editLink()
        try editing.settleLinkCard()
        let field = try #require(editing.window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("https://b.example", replacementRange: field.selectedRange())
        try editing.key(36, "\r")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.markdown == "See [the docs](https://b.example) here.\n")
    }

    /// A card with the keyboard stays, at the view's edge, as its link scrolls away, its block kept mounted; one a click
    /// showed goes, unless a field has the keyboard.
    @Test
    func aLinkCardWithTheKeyboardStaysAsItsLinkScrollsAway() throws {
        let paragraphs = (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing("See [the docs](https://a.example) here.\n\n\(paragraphs)\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.list.engine.editLink()
        try editing.settleLinkCard()
        editing.list.engine.scroll(toLeaf: 60)
        #expect(editing.list.engine.linkCardHasKeyboard)
        #expect(editing.list.engine.mounted[editing.list.engine.index.firstItem(ofLeaf: 0)] != nil)
        let frame = try #require((editing.list.engine.linkCard?.overlay as? NSView)?.frame)
        #expect(editing.list.contentView.frame.contains(frame))

        try editing.key(53, "\u{1b}")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
        #expect(editing.list.engine.mounted[0] != nil)
        try editing.clickText(0, 6)
        #expect(editing.caret == DocumentPosition(index: 0, offset: 6))
        #expect(editing.list.engine.isLinkCardPassive)
        editing.list.engine.scroll(toLeaf: 60)
        #expect(editing.list.engine.linkCard == nil)

        // Clicked into, it holds what's typed there as one from ⌘K does, wherever the keyboard goes next.
        editing.list.engine.scroll(toLeaf: 0)
        try editing.clickText(0, 6)
        try editing.focusLinkCard()
        editing.list.engine.scroll(toLeaf: 60)
        #expect(editing.list.engine.linkCardHasKeyboard)
        editing.window.makeFirstResponder(nil)
        editing.list.engine.scroll(toLeaf: 30)
        #expect(editing.list.engine.linkCard != nil)
    }

    /// Cancel puts back the selection ⌘K was given over, scrolled into view, its link having scrolled away under the
    /// card; a reload taking the card's link leaves the keyboard in the document; and an address pasted across lines is
    /// one address.
    @Test
    func theLinkCardPutsBackWhatItWasOpenedOver() throws {
        let paragraphs = (0..<80).map { "Paragraph \($0)." }.joined(separator: "\n\n")
        let editing = Editing("See the docs here.\n\n\(paragraphs)\n")
        defer { editing.close() }
        editing.list.engine.select(anchor: DocumentPosition(index: 0, offset: 4), focus: DocumentPosition(index: 0, offset: 12))
        editing.list.engine.editLink()
        try editing.settleLinkCard()
        editing.list.engine.scroll(toLeaf: 60)
        try editing.key(53, "\u{1b}")
        let view = try #require(editing.focused)
        #expect(view.selectedRange() == NSRange(location: 4, length: 8))
        #expect(view.frameInList.intersects(editing.list.contentView.bounds))

        editing.list.engine.editLink()
        try editing.settleLinkCard()
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("the docs", "https://docs.\nexample")
        #expect(editing.markdown.hasPrefix("See [the docs](https://docs.example) here.\n"))

        editing.list.engine.editLink()
        try editing.settleLinkCard()
        #expect(editing.list.engine.linkCardHasKeyboard)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Reloaded.\n")))
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.window.firstResponder === editing.list.canvas)
    }
}

extension EditorWindowTests {
    /// ⌘K at a caret gives a new link's Text field the keyboard; Done with nothing changed leaves a reference link as
    /// it's written, while Remove Link takes off one with no address; and Cancel puts back a selection deep in a paragraph
    /// taller than the view, scrolled to it.
    @Test
    func theLinkCardStartsWhereItsLinkNeedsIt() throws {
        let editing = Editing("See [the docs][d] here.\n\n[d]: https://a.example\n")
        defer { editing.close() }
        editing.place(0, 2)
        editing.list.engine.editLink()
        try editing.settleLinkCard()
        let field = (editing.window.firstResponder as? NSTextView)?.delegate as? NSTextField
        #expect(field?.placeholderString == "Text")
        try editing.key(53, "\u{1b}")

        editing.place(0, 6)
        editing.list.engine.editLink()
        let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        host.rootView.onApply("the docs", "https://a.example")
        #expect(editing.markdown == "See [the docs][d] here.\n\n[d]: https://a.example\n")
        editing.list.engine.editLink()
        let retyped = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        retyped.rootView.onApply("the docs", "a.example")
        #expect(editing.markdown == "See [the docs][d] here.\n\n[d]: https://a.example\n")

        // Remove Link takes off a link with no address too.
        let empty = Editing("See [the docs]() here.\n")
        defer { empty.close() }
        empty.place(0, 6)
        empty.list.engine.editLink()
        let emptyHost = try #require(empty.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
        emptyHost.rootView.onRemove()
        #expect(empty.markdown == "See the docs here.\n")

        let words = String(repeating: "Some words in a long paragraph. ", count: 120)
        let tall = Editing("\(words)last\n\nAfter.\n")
        defer { tall.close() }
        let end = words.utf16.count + 4
        tall.list.engine.select(anchor: DocumentPosition(index: 0, offset: end - 4), focus: DocumentPosition(index: 0, offset: end))
        tall.list.engine.editLink()
        try tall.settleLinkCard()
        tall.list.engine.scroll(toLeaf: 0)
        try tall.key(53, "\u{1b}")
        let view = try #require(tall.focused)
        #expect(view.selectedRange() == NSRange(location: end - 4, length: 4))
        let shown = tall.list.engine.caretRect(in: view, at: end)
        #expect(shown.intersects(tall.list.contentView.bounds))
    }

    /// Done refused (a Replace changed the text under the card) beeps and leaves the keyboard the card had in the
    /// document, not nowhere.
    @Test
    func aRefusedLinkCardLeavesTheKeyboardInTheDocument() throws {
        let editing = Editing("See [the docs](https://a.example) here.\n")
        defer { editing.close() }
        editing.place(0, 6)
        editing.list.engine.editLink()
        try editing.settleLinkCard()
        editing.list.replaceFound(NSRange(location: 0, length: 3), with: "Saw")
        #expect(editing.list.engine.linkCard != nil)
        let field = try #require(editing.window.firstResponder as? NSTextView)
        field.selectAll(nil)
        field.insertText("https://b.example", replacementRange: field.selectedRange())
        try editing.settleLinkCard()
        try editing.key(36, "\r")
        #expect(editing.markdown == "Saw [the docs](https://a.example) here.\n")
        #expect(editing.list.engine.linkCard == nil)
        #expect(editing.window.firstResponder === editing.list.canvas)
    }

    /// The address alone gains `https://`, not the text it shows as; a file beside the note, and an address the card left
    /// as it was, stay.
    @Test
    func anAddressTypedWithoutItsSchemeLinksToTheWeb() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        try folder.write("Plan", to: "plan.com")
        let editing = Editing("Start\n\nSee [old](b.example) here.\n")
        defer { editing.close() }
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        let apply = { (leaf: Int, offset: Int, text: String, address: String) in
            editing.place(leaf, offset)
            editing.list.engine.editLink()
            let host = try #require(editing.list.engine.linkCard?.overlay as? NSHostingView<LinkCard>)
            host.rootView.onApply(text, address)
        }
        try apply(0, 0, "", " www.apple.com\n")
        #expect(editing.markdown.hasPrefix("[www.apple.com](https://www.apple.com)Start\n"))
        try apply(0, 2, "www.apple.com", "apple.com/mac")
        #expect(editing.markdown.hasPrefix("[www.apple.com](https://apple.com/mac)Start\n"))
        try apply(0, 2, "Plan", "plan.com")
        #expect(editing.markdown.hasPrefix("[Plan](plan.com)Start\n"))
        try apply(1, 5, "new", "b.example")
        #expect(editing.markdown.hasSuffix("See [new](b.example) here.\n"))
    }
}

extension EditorWindowTests.Editing {
    /// A click on leaf `leaf`'s text at `offset`, pressed and released on its block's view: held for `ticks` of the drag's
    /// timer, and slipping `slip` points to the right before it's released.
    func clickText(_ leaf: Int, _ offset: Int, ticks: Int = 0, slip: CGFloat = 0) throws {
        try clickText(leaf, at: try point(leaf, offset), ticks: ticks, slip: slip)
    }

    /// A click at `point`, in the window, on leaf `leaf`'s block's view, as `clickText(_:_:ticks:slip:)`.
    func clickText(_ leaf: Int, at point: NSPoint, ticks: Int = 0, slip: CGFloat = 0) throws {
        let view = try #require(list.engine.mounted[list.engine.index.firstItem(ofLeaf: leaf)]?.view.textBlock)
        let released = NSPoint(x: point.x + slip, y: point.y)
        let event = { (type: NSEvent.EventType, location: NSPoint) throws -> NSEvent in
            try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
        }
        var events = try (0..<ticks).map { _ in try tick() }
        if slip != 0 {
            events.append(try event(.leftMouseDragged, released))
        }
        events.append(try event(.leftMouseUp, released))
        list.dragEvents = { follow in
            for event in events {
                guard follow(event) else {
                    return
                }
            }
        }
        defer { list.dragEvents = nil }
        view.mouseDown(with: try event(.leftMouseDown, point))
    }

    /// Gives the link card's address field (its last) the keyboard, as a click into it does.
    func focusLinkCard() throws {
        let host = try #require(list.engine.linkCard?.overlay as? NSView)
        // SwiftUI makes a field's view as it lays the card out.
        host.layoutSubtreeIfNeeded()
        let field = try #require(Self.textFields(in: host).last { $0.isEditable })
        window.makeFirstResponder(field)
        try settleLinkCard()
        try #require(list.engine.linkCardHasKeyboard)
    }

    /// Lays the card out as the window would show it: its buttons take Return and Esc as its body shows a field focused.
    func settleLinkCard() throws {
        try #require(list.engine.linkCard?.overlay as? NSView).layoutSubtreeIfNeeded()
    }

    static func textFields(in view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(textFields(in:))
    }

    /// A key as the app hands it on: the window's key equivalents first (a card's default and cancel buttons), then the
    /// first responder.
    func key(_ keyCode: UInt16, _ characters: String) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
        if !window.performKeyEquivalent(with: event) {
            window.sendEvent(event)
        }
    }
}
