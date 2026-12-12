import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// Find's Replace in a window with the app's session: the caret it leaves.
extension SnapshotTests {
    /// A match in HTML find showed the source of, replaced with the document holding the keyboard, leaves the caret after
    /// what replaced it in that source: the block after, which the commit gives the keyboard for a moment, shows the HTML
    /// rendered again, and the replacement shows its source once more.
    @Test
    @MainActor
    func aReplacementInHTMLsSourceLeavesTheCaretThere() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "Intro.\n\n<div class=\"note\">a fox here</div>\n\nAfter it.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        let text = DocumentText(try #require(list.engine.document))
        let found = (text.text(ofLeaf: 1) as NSString).range(of: "fox")
        let fox = NSRange(location: text.start(ofLeaf: 1) + found.location, length: found.length)
        list.findClient.selectedRanges = [NSValue(range: fox)]
        let html = try #require(list.engine.document?.leaves[1].id)
        try #require(list.engine.revealedBlock == html)
        list.findClient.replaceCharacters(in: fox, with: "cat")
        #expect(list.engine.revealedBlock == html)
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        #expect(block.string == "<div class=\"note\">a cat here</div>")
        #expect(block.selectedRange() == NSRange(location: ("<div class=\"note\">a cat" as NSString).length, length: 0))
        await hosted.window.deactivate()
    }

    /// Replacing in HTML whose source shows much taller than its rendering, scrolled deep into the source, leaves the view
    /// where it was, over the caret: shown rendered for a moment, the block couldn't hold it there.
    @Test
    @MainActor
    func aReplacementDeepInTallHTMLKeepsTheView() async throws {
        let links = (1...10).map { number in
            let path = "a/very/long/path/segment/that/makes/the/source/wrap/onto/more/lines/number/and/then/some/more/segments/to/make"
                + "/it/wrap/over/three/whole/lines/of/the/editor/at/this/width/\(number)/index.html"
            return "<a href=\"https://example.com/\(path)\">Link \(number == 10 ? "fox" : "\(number)")</a><br>"
        }
        let filler = (1...10).map { "Filler \($0) paragraph text." }.joined(separator: "\n\n")
        let markdown = "Intro.\n\n<div>\n" + links.joined(separator: "\n") + "\n</div>\n\nAfter it.\n\n" + filler + "\n"
        let hosted = try await HostedWorkspace(files: ["Note.md": markdown], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 0, offset: 0))
        let text = DocumentText(try #require(list.engine.document))
        let found = (text.text(ofLeaf: 1) as NSString).range(of: "fox")
        let fox = NSRange(location: text.start(ofLeaf: 1) + found.location, length: found.length)
        list.findClient.selectedRanges = [NSValue(range: fox)]
        list.engine.scroll(toLeaf: 1, offset: 400)
        _ = await hosted.settle { false }
        let top = list.contentView.bounds.minY
        list.findClient.replaceCharacters(in: fox, with: "cat")
        _ = await hosted.settle { false }
        #expect(abs(list.contentView.bounds.minY - top) < 1)
        let block = try #require(hosted.host.firstResponder as? TextBlockView)
        #expect(block.selectedRange() == NSRange(location: NSMaxRange(found), length: 0))
        await hosted.window.deactivate()
    }
}
