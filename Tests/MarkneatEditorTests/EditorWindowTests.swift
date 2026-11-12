import AppKit
import MarkneatKit
import SwiftUI
import Testing

@testable import MarkneatEditor

/// Every editor test that hosts a window. `.serialized` keeps their windows from rendering concurrently.
@Suite(.serialized)
@MainActor
struct EditorWindowTests {
    static let accent = NSColor(srgbRed: 0.8, green: 0.13, blue: 0.21, alpha: 1)

    @Test
    func sourceEditorColorsTheLinesOnScreen() throws {
        let controller = SourceEditorController()
        controller.load("# Title\n\n**bold** and `code`\n\n```\n# inside\n```\n")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        let layoutManager = try #require(textView.layoutManager)
        // What AppKit does before the next draw, which an off-screen layer-backed window doesn't do synchronously.
        textView.viewWillDraw()

        func color(at index: Int) -> NSColor? {
            layoutManager.temporaryAttribute(.foregroundColor, atCharacterIndex: index, effectiveRange: nil) as? NSColor
        }
        #expect(color(at: 3) == Self.accent)
        #expect(color(at: 0) == .tertiaryLabelColor)
        #expect(color(at: 9) == .tertiaryLabelColor)
        #expect(color(at: 22) == .systemPurple)
        // A `#` inside a fence is code, not a heading: the fence's state carried down from the line opening it.
        #expect(color(at: 35) == .systemPurple)
    }

    /// ⌘⌫ is no menu's key equivalent, so a focused text view gets it and deletes to the start of the line.
    @Test
    func commandDeleteDeletesToTheStartOfTheLine() throws {
        let controller = SourceEditorController()
        controller.load("first\nsecond line")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        host.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 18, length: 0))

        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: host.windowNumber,
            context: nil, characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51
        ))
        host.sendEvent(event)
        #expect(controller.currentText() == "first\n")
    }

    /// Escape opens no completion list, and ⇧Return breaks the line: both reach the text view, as no menu claims them.
    @Test
    func escapeAndShiftReturnStayWithTheText() throws {
        let controller = SourceEditorController()
        controller.load("line")
        let host = Self.host(controller)
        defer { host.close() }
        let textView = try #require(controller.textView)
        host.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: 4, length: 0))

        host.sendEvent(try Self.key("\u{1B}", keyCode: 53, in: host))
        #expect(controller.currentText() == "line")
        #expect(NSApp.windows.allSatisfy { !($0 is NSPanel) || !$0.isVisible })
        host.sendEvent(try Self.key("\r", keyCode: 36, modifiers: .shift, in: host))
        #expect(controller.currentText() == "line\n")
    }

    @Test
    func textSurvivesTheViewBeingRebuilt() throws {
        let controller = SourceEditorController()
        controller.load("kept")
        let first = Self.host(controller)
        controller.textView?.insertText(" and typed", replacementRange: NSRange(location: 4, length: 0))
        first.contentView = NSView()
        first.close()

        let second = Self.host(controller)
        defer { second.close() }
        #expect(controller.textView?.string == "kept and typed")
    }

    /// An input method's composition lands in the text, reported as a change, when the app commits the text (a mode
    /// switch, a flush): marked text alone is no change the app hears of.
    @Test
    func finishingACompositionLandsItInTheText() throws {
        let controller = SourceEditorController()
        controller.load("Hello")
        let window = Self.host(controller)
        defer { window.close() }
        let view = try #require(controller.textView)
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        var changes = 0
        controller.onTextChange = { changes += 1 }
        controller.finishComposition()
        #expect(!view.hasMarkedText())
        #expect(controller.currentText() == "Helloか")
        #expect(changes > 0)
    }

    /// A composition lands in the text, reported as a change, as the keyboard leaves the editor: nothing could reach it
    /// there again, and the app's commit of the text waits while one is open.
    @Test
    func leavingTheEditorCommitsAComposition() throws {
        let controller = SourceEditorController()
        controller.load("Hello")
        let window = Self.host(controller)
        defer { window.close() }
        let view = try #require(controller.textView)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 5, length: 0))
        view.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        var changes = 0
        controller.onTextChange = { changes += 1 }
        window.makeFirstResponder(nil)
        #expect(!controller.isComposing)
        #expect(controller.currentText() == "Helloか")
        #expect(changes > 0)
    }

    private static func key(_ characters: String, keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
        ))
    }

    /// Hosts the editor in an off-screen window, laid out and drawn once.
    private static func host(_ controller: SourceEditorController) -> NSWindow {
        let view = SourceEditorView(
            controller: controller,
            isEditable: true,
            fontSize: 13,
            checksSpelling: false,
            checksGrammar: false,
            theme: SourceTheme(accent: accent)
        )
        let window = NSWindow(
            contentRect: CGRect(x: -3000, y: -3000, width: 480, height: 320),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        // Twice: the first pass sizes the hosted scroll view, the second draws the text view at that size.
        for _ in 0..<2 {
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        return window
    }
}
