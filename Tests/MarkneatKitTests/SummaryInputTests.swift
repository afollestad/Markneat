import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// What a sidebar row says about a Markdown file, and how much of the file that reads.
struct SummaryInputTests {
    private func excerpt(_ text: String, name: String = "Note", isCut: Bool = false) -> String? {
        SummaryInput(document: MarkdownParser.parse(SourceBuffer(bytes: Array(text.utf8))), isCut: isCut, name: name).excerpt
    }

    @Test
    func theExcerptIsTheFirstParagraphsOpeningSentence() {
        #expect(excerpt("---\ntitle: Groceries\n---\n\n# Groceries\n\nMilk, eggs,\nand bread.  Also coffee.\n") == "Milk, eggs, and bread.")
        #expect(excerpt("- Buy milk. Then more.\n") == "Buy milk.")
        #expect(excerpt("> Quoted first. Second.\n") == "Quoted first.")
        #expect(excerpt("今日は良い天気です。明日は雨。\n") == "今日は良い天気です。")
        #expect(excerpt("> [!NOTE]\n> Useful text. More.\n") == "[!NOTE] Useful text.")
        #expect(excerpt("See https://example.com/watch?v=abc for it. Then more.\n") == "See https://example.com/watch?v=abc for it.")
        #expect(excerpt("Wow!That was fast. Yes.\n") == "Wow!That was fast.")
        #expect(excerpt("ありがとう!今日は楽しかった。\n") == "ありがとう!")
        #expect(excerpt("本当?明日来る。\n") == "本当?")
        #expect(excerpt("今日は晴れ。Then rain.\n") == "今日は晴れ。")
        #expect(excerpt("彼は振り返った。「待って」と言った。\n") == "彼は振り返った。")
        #expect(excerpt("「了解。」3時に来た。\n") == "「了解。」")
        #expect(excerpt("1.はじめに\n本稿では概要を述べる。\n") == "1.はじめに 本稿では概要を述べる。")
        #expect(excerpt("![[画像.png]] Text. More.\n") == "![[画像.png]] Text.")
        #expect(excerpt("No ending punctuation\n") == "No ending punctuation")
    }

    /// HTML's tags are left out, though the editor shows them.
    @Test
    func blocksThatSayNothingAreSkipped() {
        #expect(excerpt("![Photo](a.png)\n\n```\ncode\n```\n\n| A |\n|---|\n| b |\n\nAt last. Text.\n") == "At last.")
        #expect(excerpt("A <kbd>key</kbd> claim. More.\n") == "A key claim.")
        #expect(excerpt("```swift\nlet x = 1\n```\n") == nil)
        #expect(excerpt("") == nil)
    }

    /// A heading stands in only without a paragraph, and only one that says more than the file's name.
    @Test
    func aHeadingStandsInForAMissingParagraph() {
        #expect(excerpt("# Plans for June\n") == "Plans for June")
        #expect(excerpt("# Kyoto\n", name: "kyoto") == nil)
        #expect(excerpt("# Trip: Kyoto\n\n## Temples\n", name: "Trip Kyoto") == "Temples")
    }

    @Test
    func aFirstLineThatNamedTheFileIsSkipped() {
        #expect(excerpt("Groceries\n\n- Milk\n- Eggs\n", name: "Groceries") == "Milk")
        #expect(excerpt("Call the bank\nabout the card. Then more.\n", name: "Call the bank") == "about the card.")
        #expect(excerpt("Kyoto is lovely. Go.\n", name: "Kyoto") == "Kyoto is lovely.")
        #expect(excerpt("Groceries\n\n- Milk\n", name: "Groceries 2") == "Milk")
        #expect(excerpt("# Meeting notes\n", name: "Meeting Notes 2") == nil)
        // Cut to make the name, a long first line keeps what the name doesn't show.
        let line = "Met with Sam about the budget. We agreed to cut travel by half and revisit in March when the numbers are in."
        let rest = "We agreed to cut travel by half and revisit in March when the numbers are in."
        #expect(excerpt(line + "\n", name: AutoNamer.sanitizedStem(line)) == rest)
        #expect(excerpt("- Tea\n- Mug\n", name: "Teacher gifts") == "Tea")
        let journal = "Groceries. Milk, eggs, bread. Also need to pick up the dry cleaning on the way home from work today."
        let errand = "Also need to pick up the dry cleaning on the way home from work today."
        #expect(excerpt(journal + "\n", name: AutoNamer.sanitizedStem(journal)) == errand)
        let japanese = "今日は良い天気です。" + String(repeating: "明日は雨が降るでしょう。", count: 8)
        #expect(excerpt(japanese + "\n", name: AutoNamer.sanitizedStem(japanese)) == "明日は雨が降るでしょう。")
        let quoted = "「おはよう。」" + String(repeating: "と彼は言った。", count: 12)
        #expect(excerpt(quoted + "\n", name: AutoNamer.sanitizedStem(quoted)) == "と彼は言った。")
        #expect(excerpt("Paris\n", name: "Trip to Paris") == "Paris")
        // Under 80 characters, but cut to fit the file system's name limit.
        let thai = String(repeating: "ที่นี่", count: 14) + ". ต่อไป."
        #expect(excerpt(thai + "\n", name: AutoNamer.sanitizedStem(thai)) == "ต่อไป.")
    }

    @Test
    func aLongSentenceIsCapped() throws {
        let text = try #require(excerpt(String(repeating: "word ", count: 100) + "end.\n"))
        #expect(text.count == SummaryInput.excerptLength && text.hasSuffix("…"))
    }

    /// With nothing whole before the block a cut lands in, the row has no summary.
    @Test
    func theBlockACutLandsInIsDropped() {
        #expect(excerpt("# Title\n\nWhole. Paragraph.\n\nCut off mid\n", isCut: true) == "Whole.")
        #expect(excerpt("Cut off mid\n", isCut: true) == nil)
        #expect(excerpt("---\ntitle: x\n\ntags: y\nmore\n", isCut: true) == nil)
        #expect(excerpt("---\n\nAfter a divider. More.\n\nCut\n", isCut: true) == "After a divider.")
        #expect(excerpt("---\ntitle: x\n---\n\nBody. More.\n\nCut\n", isCut: true) == "Body.")
        // Cut before a line past the limit, an embedded image's data.
        #expect(excerpt("# Bug\n\nWhat I saw. More.\n\n", name: "Bug", isCut: true) == "What I saw.")
        #expect(excerpt("# Bug\r\n\r\nWhat I saw. More.\r\n \r\n", name: "Bug", isCut: true) == "What I saw.")
    }

    /// The reader takes no more than the start of a file far past the limit, whatever its first block's length.
    @Test
    func aLongFileIsSummarizedFromItsStart() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let filler = String(repeating: "Filler text goes on. ", count: 50) + "\n\n"
        let long = try folder.write("Opening line. More.\n\n" + String(repeating: filler, count: 3_000), to: "Long.md")
        let line = try folder.write(String(repeating: "x", count: SummaryInput.readLimit * 2), to: "Line.md")
        let matter = try folder.write("---\n" + String(repeating: "key: value\n", count: 200_000) + "---\n\nBody.\n", to: "Matter.md")

        #expect(excerpt(of: long) == "Opening line.")
        #expect(excerpt(of: line) == nil)
        #expect(excerpt(of: matter) == nil)
    }

    @Test
    func tasksAreCountedOnlyInAWholeFile() {
        let document = MarkdownParser.parse(SourceBuffer(bytes: Array("Plan. More.\n\n- [x] One\n- [ ] Two\n".utf8)))
        #expect(SummaryInput(document: document, isCut: false, name: "Note").tasks == TaskProgress(done: 1, total: 2))
        #expect(SummaryInput(document: document, isCut: true, name: "Note").tasks == .none)
    }

    @Test
    func anUnchangedFileIsNotReadAgain() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("Hello. There.\n", to: "A.md").resolvingSymlinksInPath().path

        guard case .read(let stamp, let input) = SummaryReader.read(file, known: nil) else {
            Issue.record("Expected a read")
            return
        }
        #expect(input.excerpt == "Hello.")
        #expect(SummaryReader.read(file, known: stamp) == .unchanged)
        try Data("Changed. Now.\n".utf8).write(to: URL(fileURLWithPath: file))
        #expect(SummaryReader.read(file, known: stamp) != .unchanged)
        try FileManager.default.removeItem(atPath: file)
        #expect(SummaryReader.read(file, known: stamp) == .gone)
    }

    @Test
    func aFileDatedBefore1677IsRead() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let file = try folder.write("Old. Very.\n", to: "Old.md").resolvingSymlinksInPath().path
        var times = [timespec(tv_sec: 0, tv_nsec: 0), timespec(tv_sec: -10_000_000_000, tv_nsec: 0)]
        #expect(utimensat(AT_FDCWD, file, &times, 0) == 0)

        guard case .read(_, let input) = SummaryReader.read(file, known: nil) else {
            Issue.record("Expected a read")
            return
        }
        #expect(input.excerpt == "Old.")
    }

    @Test
    func theReaderLeavesAPipe() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let pipe = folder.url.appendingPathComponent("Pipe.md").path
        #expect(mkfifo(pipe, 0o600) == 0)
        #expect(SummaryReader.read(URL(fileURLWithPath: pipe).resolvingSymlinksInPath().path, known: nil) == .unreadable)
    }

    @Test
    func theReaderOpensOnlyOrdinaryFilesHeldHere() {
        var info = stat()
        info.st_mode = S_IFREG
        #expect(SummaryReader.isReadable(info))
        info.st_flags = UInt32(SF_DATALESS)
        #expect(!SummaryReader.isReadable(info))
        info.st_flags = 0
        info.st_mode = S_IFIFO
        #expect(!SummaryReader.isReadable(info))
    }

    private func excerpt(of url: URL) -> String? {
        guard case .read(_, let input) = SummaryReader.read(url.resolvingSymlinksInPath().path, known: nil) else {
            return nil
        }
        return input.excerpt
    }
}
