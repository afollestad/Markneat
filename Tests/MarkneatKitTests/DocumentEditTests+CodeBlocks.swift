import Foundation
import Testing

@testable import MarkneatKit

/// Code fences and rules typed as a paragraph, turned into their blocks by Return (`ReturnShortcut`), and the paragraph
/// the caret leaves a code block for.
extension DocumentEditTests {
    @Test(arguments: [
        ("```", ReturnShortcut.codeFence(character: UInt8(ascii: "`"), length: 3, info: "")),
        ("```swift", .codeFence(character: UInt8(ascii: "`"), length: 3, info: "swift")),
        ("````  js extra ", .codeFence(character: UInt8(ascii: "`"), length: 4, info: "js extra")),
        ("~~~ruby", .codeFence(character: UInt8(ascii: "~"), length: 3, info: "ruby")),
        ("---", .divider),
        ("* * *", .divider),
        ("___", .divider)
    ])
    func returnShortcutsMatchWholeParagraphs(text: String, expected: ReturnShortcut) {
        #expect(ReturnShortcut.matching(text) == expected)
    }

    /// Not a fence or a rule: too short, mixed characters, a backtick in a backtick fence's info (inline code), text
    /// after a rule, or more than one line.
    @Test(arguments: ["``", "--", "-*-", "```a`b", "--- x", "```\nx", ""])
    func returnShortcutsIgnoreOtherText(text: String) {
        #expect(ReturnShortcut.matching(text) == nil)
    }

    @Test
    func aFenceParagraphBecomesAnEmptyCodeBlock() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n"))
        // A paragraph whose text is a fence, as typed.
        document.insert([(kind: .paragraph, content: .inline(InlineContent(text: "```swift")))], at: 1, containers: .root)
        #expect(document.apply(.codeFence(character: UInt8(ascii: "`"), length: 3, info: "swift"), at: 1) == 1)
        #expect(document.leaves[1].kind == .code(.fenced(character: UInt8(ascii: "`"), length: 3, info: "swift")))
        document.replaceContent(at: 1, with: .text("let x = 1"))
        #expect(written(document) == "Intro.\n\n```swift\nlet x = 1\n```\n")
        #expect(readsBack(document))
    }

    @Test
    func aRuleParagraphBecomesADividerWithAParagraphAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("- Intro.\n"))
        document.insert([(kind: .paragraph, content: .inline(InlineContent(text: "---")))], at: 1, containers: document.leaves[0].containers)
        #expect(document.apply(.divider, at: 1) == 2)
        #expect(document.leaves[1].kind == .thematicBreak)
        #expect(document.leaves[2].containers == document.leaves[1].containers)
        document.replaceContent(at: 2, with: .inline(InlineContent(text: "After.")))
        #expect(readsBack(document))
        // A styled paragraph, or one that isn't the rule's whole text, stays as it is.
        #expect(!document.canApply(.divider, at: 0))
    }

    /// A tilde fence's info may start with a tilde, which written right after the fence would lengthen it past its
    /// closer; and a rule written escaped (`\---`) stays a paragraph.
    @Test
    func fenceInfoStartingWithItsCharacterReadsBack() {
        var document = MarkdownParser.parse(SourceBuffer("Intro.\n"))
        document.insert([(kind: .paragraph, content: .inline(InlineContent(text: "~~~ ~x")))], at: 1, containers: .root)
        #expect(document.apply(.codeFence(character: UInt8(ascii: "~"), length: 3, info: "~x"), at: 1) == 1)
        document.replaceContent(at: 1, with: .text("code"))
        #expect(written(document) == "Intro.\n\n~~~ ~x\ncode\n~~~\n")
        #expect(readsBack(document))
        let escaped = MarkdownParser.parse(SourceBuffer("\\---\n"))
        #expect(!escaped.canApply(.divider, at: 0))
    }

    @Test
    func leavingACodeBlockFindsOrMakesAParagraphAfterIt() {
        var document = MarkdownParser.parse(SourceBuffer("```\ncode\n```\n\nNext.\n"))
        #expect(document.emptyParagraph(after: 0) == nil)
        #expect(document.insertParagraph(after: 0) == 1)
        #expect(document.emptyParagraph(after: 0) == 1)
        // An empty paragraph writes only blank lines.
        #expect(readsBack(document))
    }
}
