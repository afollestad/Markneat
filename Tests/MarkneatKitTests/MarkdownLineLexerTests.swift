import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

struct MarkdownLineLexerTests {
    /// Each token as its kind and the text it covers.
    private func tokens(_ line: String, in state: MarkdownLineLexer.State = .normal, isFirstLine: Bool = false) -> [String] {
        let units = Array(line.utf16)
        return MarkdownLineLexer.lex(line, startingIn: state, isFirstLine: isFirstLine).tokens.map { token in
            let text = String(utf16CodeUnits: Array(units[token.range]), count: token.range.count)
            return "\(token.kind):\(text)"
        }
    }

    @Test
    func headingsAndBreaks() {
        #expect(tokens("## Title") == ["headingMarker:##", "heading: Title"])
        #expect(tokens("#hashtag") == [])
        #expect(tokens("* * *") == ["thematicBreak:* * *"])
        #expect(tokens("---") == ["thematicBreak:---"])
    }

    @Test
    func containersAndTaskBoxes() {
        #expect(tokens("> - [x] Done") == ["quoteMarker:> ", "listMarker:- ", "taskBox:[x]"])
        #expect(tokens("12. Twelve") == ["listMarker:12. "])
        #expect(tokens("-not a list") == [])
    }

    @Test
    func inlines() {
        #expect(tokens("**bold** and _it_") == ["emphasisMarker:**", "emphasisMarker:**", "emphasisMarker:_", "emphasisMarker:_"])
        #expect(tokens("snake_case_name") == [])
        #expect(tokens("use `a*b` here") == ["code:`a*b`"])
        #expect(tokens("[Site](https://x.y) ![alt](a.png)") == ["link:[Site]", "url:(https://x.y)", "link:![alt]", "url:(a.png)"])
        #expect(tokens("<https://x.y> <br> \\*") == ["url:<https://x.y>", "html:<br>", "escape:\\*"])
        #expect(tokens("~~gone~~ ~not~") == ["emphasisMarker:~~", "emphasisMarker:~~"])
    }

    @Test
    func fencesCarryStateAcrossLines() {
        let open = MarkdownLineLexer.lex("```swift", startingIn: .normal)
        let swift = CodeTokenizer.language(named: "swift")
        #expect(open.next == .fencedCode(MarkdownLineLexer.OpenFence(character: MarkdownLineLexer.backtick, length: 3, language: swift)))
        let inside = MarkdownLineLexer.lex("# not a heading", startingIn: open.next)
        #expect(inside.tokens == [MarkdownLineToken(0..<15, .codeBlock)])
        #expect(inside.next == open.next)
        #expect(MarkdownLineLexer.lex("``", startingIn: open.next).next == open.next)
        #expect(MarkdownLineLexer.lex("````", startingIn: open.next).next == .normal)
        #expect(MarkdownLineLexer.lex("~~~", startingIn: open.next).next == open.next)
        #expect(MarkdownLineLexer.lex("``` not ` a fence", startingIn: .normal).next == .normal)
    }

    /// A fence knows the language its info string's first word names, as the rendered view reads it, so its lines are
    /// colored as that language; a fence naming none, or one the tokenizer doesn't know, has none.
    @Test
    func fencesKnowTheirLanguage() {
        func language(opening line: String) -> CodeLanguage? {
            guard case .fencedCode(let open) = MarkdownLineLexer.lex(line, startingIn: .normal).next else {
                Issue.record("\(line) opened no fence")
                return nil
            }
            #expect(MarkdownLineLexer.state(after: line, startingIn: .normal) == .fencedCode(open))
            return open.language
        }
        #expect(language(opening: "```Swift title=\"Trains\"") == CodeTokenizer.language(named: "swift"))
        #expect(language(opening: "> ~~~ py") == CodeTokenizer.language(named: "python"))
        #expect(language(opening: "- ```\tjson") == CodeTokenizer.language(named: "json"))
        #expect(language(opening: "```") == nil)
        #expect(language(opening: "```mermaid") == nil)

        let changes = MarkdownLineLexer.stateChanges(in: "```rust\nfn main() {}\n```\n")
        guard case .fencedCode(let open) = changes[1].state else {
            Issue.record("No fence in \(changes)")
            return
        }
        #expect(open.language == CodeTokenizer.language(named: "rust"))
    }

    /// A fence in a quote or a list item closes behind the same quote markers and indent, and ends with its quote.
    @Test
    func fencesInsideContainersCloseThere() {
        var state = MarkdownLineLexer.lex("> ```", startingIn: .normal).next
        #expect(tokens("> let x", in: state) == ["quoteMarker:> ", "codeBlock:let x"])
        state = MarkdownLineLexer.lex("> let x", startingIn: state).next
        #expect(MarkdownLineLexer.lex("> ```", startingIn: state).next == .normal)
        #expect(MarkdownLineLexer.lex("after the quote", startingIn: state).next == .normal)

        state = MarkdownLineLexer.lex("  - ```", startingIn: .normal).next
        #expect(MarkdownLineLexer.lex("    code", startingIn: state).next == state)
        #expect(MarkdownLineLexer.lex("    ```", startingIn: state).next == .normal)
    }

    /// The quick state scan agrees with the full lexer on every line of a mixed document.
    @Test
    func stateScanAgreesWithTheLexer() {
        let lines = [
            "---", "title: x", "---", "> - ```swift", "let x = 1", "```", "~~~", "* a", "~~~~", "text", "  ```", "code", "```",
            "1. ```", "x", "```"
        ]
        var full = MarkdownLineLexer.State.normal
        var quick = MarkdownLineLexer.State.normal
        for (index, line) in lines.enumerated() {
            full = MarkdownLineLexer.lex(line, startingIn: full, isFirstLine: index == 0).next
            quick = MarkdownLineLexer.state(after: line, startingIn: quick, isFirstLine: index == 0)
            #expect(full == quick, "after line \(index): \(line)")
        }
    }

    @Test
    func frontMatterOnlyOpensOnTheFirstLine() {
        let open = MarkdownLineLexer.lex("---", startingIn: .normal, isFirstLine: true)
        #expect(open.next == .frontMatterStart)
        #expect(tokens("title: x", in: .frontMatterStart) == ["frontMatter:title: x"])
        #expect(MarkdownLineLexer.lex("title: x", startingIn: .frontMatterStart).next == .frontMatter)
        #expect(MarkdownLineLexer.lex("---", startingIn: .frontMatterStart).next == .normal)
        #expect(MarkdownLineLexer.lex(" ", startingIn: .frontMatterStart).next == .normal, "A divider, not front matter")
        #expect(tokens("title: x", in: .frontMatter) == ["frontMatter:title: x"])
        #expect(MarkdownLineLexer.lex("---", startingIn: .frontMatter).next == .normal)
        #expect(MarkdownLineLexer.lex("---", startingIn: .normal).next == .normal)
    }

    @Test
    func offsetsAreUTF16() {
        #expect(tokens("🧑‍🚀 **x**") == ["emphasisMarker:**", "emphasisMarker:**"])
        let token = MarkdownLineLexer.lex("🧑‍🚀 **x**", startingIn: .normal).tokens[0]
        #expect(token.range == 6..<8)
    }
}

struct WorkspacePathsTests {
    @Test
    func linkedPathsGoByTheLinkNotWhereItLeads() throws {
        let (folder, outside) = try (TemporaryFolder(), TemporaryFolder())
        defer {
            folder.cleanUp()
            outside.cleanUp()
        }
        try outside.write("", to: "b/c.md")
        let link = folder.url.appendingPathComponent("a")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside.url)
        let privateSpelling = URL(fileURLWithPath: "/private" + folder.url.resolvingSymlinksInPath().path)

        #expect(WorkspacePaths.relativePath(of: link.appendingPathComponent("b"), in: folder.url) == nil)
        #expect(WorkspacePaths.linkedPath(of: link.appendingPathComponent("b"), in: folder.url) == "a/b")
        #expect(WorkspacePaths.linkedPath(of: privateSpelling.appendingPathComponent("a"), in: folder.url) == "a")
        #expect(WorkspacePaths.linkedPath(of: outside.url.appendingPathComponent("b"), in: folder.url) == nil)
    }

    @Test
    func relativePathsMatchCanonicalSpellings() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("", to: "a/b.md")
        let sibling = URL(fileURLWithPath: folder.url.path + "Two")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sibling) }
        // The temporary folder lives under `/var`, which is `/private/var` spelled through a symlink.
        let privateSpelling = URL(fileURLWithPath: "/private" + file.resolvingSymlinksInPath().path)

        #expect(WorkspacePaths.relativePath(of: privateSpelling, in: folder.url) == "a/b.md")
        #expect(WorkspacePaths.relativePath(of: folder.url, in: folder.url) == "")
        #expect(WorkspacePaths.relativePath(of: sibling, in: folder.url) == nil)
        #expect(WorkspacePaths.ancestors(of: "a/b/c.md") == ["a", "a/b"])
        #expect(WorkspacePaths.parent(of: "a.md") == "")
        #expect(WorkspacePaths.url(of: "", in: folder.url) == folder.url)
    }
}
