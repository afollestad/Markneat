import AppKit
@testable import MarkneatEditor
@testable import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// ⌘/ between source mode and the rendered view, in a hosted window.
extension SnapshotTests {
    /// The source view lets go of the keyboard as the switch is made, before SwiftUI removes it: a key handled in
    /// between would be typed or composed there, and its commit land after the rendered view's first edits. The
    /// rendered view takes the keyboard once it shows.
    @Test
    @MainActor
    func leavingSourceModeTakesTheKeyboardFromIt() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        let document = try #require(hosted.window.document)
        await hosted.window.toggleSource()
        var source: SourceTextView?
        #expect(await hosted.settle {
            source = hosted.host.contentView.flatMap { HostedWorkspace.find(SourceTextView.self, in: $0) }
            return source?.string == "One.\n\nTwo.\n"
        })
        let view = try #require(source)
        hosted.host.makeFirstResponder(view)
        #expect(hosted.host.firstResponder === view)

        await hosted.window.toggleSource()
        #expect(!hosted.window.showsSource)
        #expect(view.window === hosted.host)
        #expect(hosted.host.firstResponder !== view)
        #expect(await hosted.settle { hosted.host.firstResponder is TextBlockView })
        #expect(document.renderedEditor.caret() != nil)
        await hosted.window.deactivate()
    }

    /// So does the rendered view as source mode shows: a key handled in between would edit the document after source
    /// mode took its text. Source mode takes the keyboard once it shows.
    @Test
    @MainActor
    func enteringSourceModeTakesTheKeyboardFromTheRenderedView() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 2))
        let block = try #require(hosted.host.firstResponder as? TextBlockView)

        await hosted.window.toggleSource()
        #expect(hosted.window.showsSource)
        #expect(block.window === hosted.host)
        #expect(hosted.host.firstResponder !== block)
        #expect(await hosted.settle { hosted.host.firstResponder is SourceTextView })
        await hosted.window.deactivate()
    }

    /// A tag typed in the header, its front matter yet to be made or not, is in the text source mode shows.
    @Test(arguments: [false, true])
    @MainActor
    func enteringSourceModeKeepsATypedTag(withFrontMatter: Bool) async throws {
        let text = withFrontMatter ? "---\ntitle: Trip\n---\n\nOne.\n" : "One.\n"
        let hosted = try await HostedWorkspace(files: ["Note.md": text], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: withFrontMatter ? 1 : 0, offset: 2))
        list.engine.insertBlock(.tags)
        let field = try #require((list.engine.frontMatterHeader?.host as? FrontMatterHeaderHost)?.field(for: .newTag))
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("beach", replacementRange: editor.selectedRange())

        await hosted.window.toggleSource()
        #expect(await hosted.settle { hosted.window.document?.editor.textView?.string.contains("tags: [beach]") == true })
        await hosted.window.deactivate()
    }

    /// Source mode takes up the rendered view's caret, the start of what it shows selected, or with neither, the start of
    /// what shows at the top, scrolled into view, with the keyboard: typing goes on where the person was, not at the
    /// file's top.
    @Test(arguments: RenderedPlace.allCases)
    @MainActor
    func enteringSourceModeKeepsThePlace(_ place: RenderedPlace) async throws {
        let text = (1...80).map { "Paragraph \($0) with some words in it." }.joined(separator: "\n\n") + "\n"
        let hosted = try await HostedWorkspace(files: ["Note.md": text], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let sixtieth = (text as NSString).range(of: "Paragraph 60 ")
        let expected: NSRange
        switch place {
        case .caret:
            list.engine.placeCaret(at: DocumentPosition(index: 59, offset: 3))
            expected = NSRange(location: sixtieth.location + 3, length: 0)
        case .selection:
            // Backward, from a caret in another block on screen, which the selection, not that block, says where to go.
            list.engine.placeCaret(at: DocumentPosition(index: 58, offset: 0))
            list.engine.select(anchor: DocumentPosition(index: 60, offset: 5), focus: DocumentPosition(index: 59, offset: 3))
            expected = NSRange(location: sixtieth.location + 3, length: 0)
        case .blocks:
            list.engine.selectBlocks(BlockSelection(anchor: 59, focus: 60))
            expected = NSRange(location: sixtieth.location, length: 0)
        case .top:
            list.engine.scroll(toLeaf: 59, offset: 2)
            expected = NSRange(location: sixtieth.location, length: 0)
        }

        await hosted.window.toggleSource()
        var source: SourceTextView?
        #expect(await hosted.settle {
            source = hosted.host.contentView.flatMap { HostedWorkspace.find(SourceTextView.self, in: $0) }
            return source != nil && hosted.host.firstResponder === source
        })
        let view = try #require(source)
        #expect(view.selectedRange() == expected)
        // A few turns laid out, as the window would be, then where the selection is laid out.
        var turns = 0
        _ = await hosted.settle {
            turns += 1
            return turns > 5
        }
        let layout = try #require(view.layoutManager)
        let container = try #require(view.textContainer)
        let shown = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: expected, actualCharacterRange: nil), in: container)
        #expect(view.visibleRect.contains(CGPoint(x: view.visibleRect.midX, y: shown.midY + view.textContainerOrigin.y)))
        await hosted.window.deactivate()
    }

    /// A field that has the keyboard as source mode shows keeps it: only the view going lets go of it.
    @Test
    @MainActor
    func enteringSourceModeLeavesAFieldTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        _ = try await hosted.list()
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        hosted.host.contentView?.addSubview(field)
        #expect(hosted.host.makeFirstResponder(field))
        let editor = hosted.host.firstResponder

        await hosted.window.toggleSource()
        #expect(await hosted.settle {
            hosted.host.contentView.flatMap { HostedWorkspace.find(SourceTextView.self, in: $0) }?.string == "One.\n\nTwo.\n"
        })
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(hosted.host.firstResponder === editor)
        // Turned down, the request is over: the keyboard coming free later, and the text moving, don't take it.
        let source = try #require(hosted.window.document?.editor.textView)
        hosted.host.makeFirstResponder(nil)
        hosted.window.document?.editor.select(0)
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(hosted.host.firstResponder !== source)
        await hosted.window.deactivate()
    }

    /// A field over the rendered view (its find bar, a link card) going with it leaves the keyboard to source mode, as
    /// source mode's find bar does the other way: it still has the keyboard as source mode's view arrives. (A field of
    /// its own stands in for the find bar, whose showing writes the shared find pasteboard.)
    @Test
    @MainActor
    func enteringSourceModeFromAFieldOverTheViewTakesTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        list.addSubview(field)
        #expect(hosted.host.makeFirstResponder(field))

        await hosted.window.toggleSource()
        #expect(await hosted.settle { hosted.host.firstResponder is SourceTextView })
        await hosted.window.deactivate()
    }

    /// Two ⌘/ in one turn, before either view shows, leave source mode with the keyboard it let go of.
    @Test
    @MainActor
    func switchingTwiceInOneTurnKeepsTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "One.\n\nTwo.\n"], open: "Note.md")
        defer { hosted.close() }
        await hosted.window.toggleSource()
        var source: SourceTextView?
        #expect(await hosted.settle {
            source = hosted.host.contentView.flatMap { HostedWorkspace.find(SourceTextView.self, in: $0) }
            return source?.string == "One.\n\nTwo.\n"
        })
        let view = try #require(source)
        hosted.host.makeFirstResponder(view)

        await hosted.window.toggleSource()
        await hosted.window.toggleSource()
        #expect(hosted.window.showsSource)
        #expect(await hosted.settle { hosted.host.firstResponder === view })
        await hosted.window.deactivate()
    }

    /// What the rendered view shows as ⌘/ goes to source mode.
    enum RenderedPlace: String, CaseIterable, Sendable {
        case caret
        case selection
        case blocks
        case top
    }
}
