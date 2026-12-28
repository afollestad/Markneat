import Foundation
import MarkneatTestSupport
import Synchronization
import Testing

@testable import MarkneatKit

/// Images in the model: where a source points, bringing a file or pasted data into a document's folder, typing
/// `![alt](source)`, and sizing one.
struct ImageTests {
    private let folder = URL(fileURLWithPath: "/Users/someone/Notes", isDirectory: true)

    @Test
    func sourcesResolveAgainstTheDocumentsFolder() {
        #expect(ImageReference(source: "images/a b.png", relativeTo: folder) == .file(URL(fileURLWithPath: "/Users/someone/Notes/images/a b.png")))
        // As cmark hands it over, percent-encoded, with a query and fragment that name no part of the file.
        #expect(ImageReference(source: "images/a%20b%231.png?v=2#top", relativeTo: folder)
            == .file(URL(fileURLWithPath: "/Users/someone/Notes/images/a b#1.png")))
        #expect(ImageReference(source: "../shared/logo.svg", relativeTo: folder) == .file(URL(fileURLWithPath: "/Users/someone/shared/logo.svg")))
        #expect(ImageReference(source: "/tmp/shot.png", relativeTo: nil) == .file(URL(fileURLWithPath: "/tmp/shot.png")))
        #expect(ImageReference(source: "file:///tmp/shot.png", relativeTo: nil) == .file(URL(fileURLWithPath: "/tmp/shot.png")))
        #expect(ImageReference(source: "https://example.com/a.png", relativeTo: folder)?.isRemote == true)
        #expect(ImageReference(source: "data:image/png;base64,iVBOR", relativeTo: nil) != nil)
        #expect(ImageReference(source: "images/a.png", relativeTo: nil) == nil)
        #expect(ImageReference(source: "javascript:alert(1)", relativeTo: folder) == nil)
        #expect(ImageReference(source: "  ", relativeTo: folder) == nil)
        // A colon after a slash is part of a path, not a scheme.
        #expect(ImageReference(source: "shots/10:30.png", relativeTo: folder) == .file(URL(fileURLWithPath: "/Users/someone/Notes/shots/10:30.png")))
    }

    @Test
    func importedFilesLandInAssetsUnderPlainNames() throws {
        let root = try TemporaryFolder()
        defer { root.cleanUp() }
        let documents = root.url.appendingPathComponent("Notes", isDirectory: true)
        let elsewhere = root.url.appendingPathComponent("Desktop", isDirectory: true)
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("pics"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let shot = elsewhere.appendingPathComponent("Screen Shot (1).PNG")
        try Data([1, 2, 3]).write(to: shot)

        #expect(try AssetImporter.importFile(shot, into: documents).source == "assets/Screen-Shot-1.png")
        #expect(try AssetImporter.importFile(shot, into: documents).source == "assets/Screen-Shot-1-2.png")
        #expect(try Data(contentsOf: documents.appendingPathComponent("assets/Screen-Shot-1.png")) == Data([1, 2, 3]))

        // Already beside the document: pointed at, not copied.
        let local = documents.appendingPathComponent("pics/Local One.png")
        try Data([4]).write(to: local)
        #expect(try AssetImporter.importFile(local, into: documents).source == "pics/Local One.png")

        // Composed, whichever way the disk spells it.
        let accented = documents.appendingPathComponent("pics/\u{DC}ber.png")
        try Data([6]).write(to: accented)
        let sources = try [
            AssetImporter.importFile(accented, into: documents).source,
            AssetImporter.importData(Data([7]), named: "U\u{308}ber", pathExtension: "png", into: documents).source
        ]
        #expect(sources.map { Array($0.utf8) } == ["pics/\u{DC}ber.png", "assets/\u{DC}ber.png"].map { Array($0.utf8) })

        #expect(try AssetImporter.importData(Data([5]), named: "", pathExtension: "PNG", into: documents).source == "assets/image.png")
    }

    @Test
    func typingAnImagesMarkdownMakesTheImage() throws {
        let typed = "See ![a garden](garden.png)"
        let match = try #require(InputRules.match(InlineContent(text: typed), caret: typed.utf16.count))
        #expect(match.content.text == "See \u{FFFC}")
        #expect(match.content.image(at: 4) == ImageSpec(source: "garden.png", alt: "a garden"))
        #expect(match.caret == 5)

        let bare = "![](shot.png)"
        #expect(try #require(InputRules.match(InlineContent(text: bare), caret: bare.utf16.count)).content.isLoneImage)
        // A link's rule still makes links, and a space in the source isn't an image yet.
        let link = "[text](a.png)"
        #expect(try #require(InputRules.match(InlineContent(text: link), caret: link.utf16.count)).content.image(at: 0) == nil)
        let spaced = "![a](my shot.png)"
        #expect(InputRules.match(InlineContent(text: spaced), caret: spaced.utf16.count) == nil)
    }

    /// A resize writes `<img>` on save, editing the tag the image was written as when it was one.
    @Test
    func resizingWritesAnImgTag() throws {
        var document = MarkdownParser.parse(SourceBuffer("A ![logo](logo.png) here\n\nThen <img src=\"b.png\" alt=\"b\" class=\"x\"> too\n"))
        guard case .inline(let first) = document.content(at: 0), case .inline(let second) = document.content(at: 1) else {
            Issue.record("Expected inline content")
            return
        }
        document.replaceContent(at: 0, with: .inline(try #require(first.resizingImage(at: 2, width: 120, height: 60))))
        document.replaceContent(at: 1, with: .inline(try #require(second.resizingImage(at: 5, width: 40, height: 30))))
        let saved = String(utf8: MarkdownSerializer.serialize(document).bytes)
        #expect(saved == """
            A <img src="logo.png" alt="logo" width="120" height="60"> here

            Then <img src="b.png" alt="b" class="x" width="40" height="30"> too

            """)
        #expect(first.resizingImage(at: 0, width: 1, height: 1) == nil)
    }

    /// An image alone in its paragraph becomes an HTML block holding its tag, as the saved line will read back, title
    /// and all; the file then reads back as the model holds it.
    @Test
    func resizingALoneImageMakesAnHTMLBlock() throws {
        var document = MarkdownParser.parse(SourceBuffer("![logo](logo.png \"The logo\")\n\nNext\n"))
        let resized = document.resizeImage(at: 0, inLeaf: 0, width: 80, height: 40)
        #expect(resized)
        #expect(document.leaves[0].kind == .htmlBlock)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes)
            == "<img src=\"logo.png\" alt=\"logo\" title=\"The logo\" width=\"80\" height=\"40\">\n\nNext\n")
        #expect(!saved.isReparsed)
        #expect(saved.unverified.isEmpty)
        // A tag written across lines, sized as it already is, goes on one line, which an HTML block starts with.
        var wrapped = MarkdownParser.parse(SourceBuffer("<img src=\"x.png\" alt=\"a\" width=\"10\"\nheight=\"20\">\n\nNext\n"))
        wrapped.resizeImage(at: 0, inLeaf: 0, width: 10, height: 20)
        let unwrapped = MarkdownSerializer.serialize(wrapped)
        #expect(String(utf8: unwrapped.bytes) == "<img src=\"x.png\" alt=\"a\" width=\"10\" height=\"20\">\n\nNext\n")
        #expect(!unwrapped.isReparsed)
        // Before the next item of a nested list, which ends the block, it needs no blank line.
        var nested = MarkdownParser.parse(SourceBuffer("- a\n  - ![x](i.png)\n  - b\n"))
        nested.resizeImage(at: 0, inLeaf: 1, width: 30, height: 40)
        #expect(nested.leaves[1].kind == .htmlBlock)
        #expect(String(utf8: MarkdownSerializer.serialize(nested).bytes)
            == "- a\n  - <img src=\"i.png\" alt=\"x\" width=\"30\" height=\"40\">\n  - b\n")
        // In a loose item, the blank line after the block is already there.
        var loose = MarkdownParser.parse(SourceBuffer("- ![a](x.png)\n\n  more\n- b\n"))
        loose.resizeImage(at: 0, inLeaf: 0, width: 30, height: 40)
        #expect(loose.leaves[0].kind == .htmlBlock)
        #expect(String(utf8: MarkdownSerializer.serialize(loose).bytes)
            == "- <img src=\"x.png\" alt=\"a\" width=\"30\" height=\"40\">\n\n  more\n- b\n")
    }

    /// An image alone in a tight item's first paragraph, with more of the item after it, stays a paragraph, its tag broken
    /// before its last attribute: an HTML block there would run on to a blank line, which would loosen the list. Sized
    /// again, it keeps that form, and an image already written so keeps it too.
    @Test(arguments: [
        ("- ![a](x.png)\n  - child\n- b\n", "- ", "  - child\n- b\n"),
        ("- <img src=\"x.png\" alt=\"a\" width=\"10\"\n  height=\"20\">\n  - child\n- b\n", "- ", "  - child\n- b\n"),
        ("1. ![a](x.png)\n   ```\n   code\n   ```\n", "1. ", "   ```\n   code\n   ```\n")
    ])
    func resizingALoneImageKeepsATightListTight(markdown: String, marker: String, rest: String) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        let indent = String(repeating: " ", count: marker.count)
        for (width, height) in [(30, 40), (50, 60)] {
            let resized = document.resizeImage(at: 0, inLeaf: 0, width: width, height: height)
            #expect(resized)
            #expect(document.leaves[0].kind == .paragraph)
            let saved = MarkdownSerializer.serialize(document)
            #expect(String(utf8: saved.bytes) == "\(marker)<img src=\"x.png\" alt=\"a\" width=\"\(width)\"\n\(indent)height=\"\(height)\">\n" + rest)
            #expect(!saved.isReparsed && saved.unverified.isEmpty)
            document = saved.document
        }
    }

    /// In an HTML block, the image counted is the one whose tag changes, and only its size.
    @Test
    func resizingAnImageInAnHTMLBlockEditsItsTag() {
        let html = "<p align=\"center\"><img src=\"a.png\" class=\"x\"> <img src=\"b.png\" width=\"10\"></p>\n"
        var document = MarkdownParser.parse(SourceBuffer(html))
        let mismatched = document.resizeImage(number: 1, source: "a.png", inHTMLBlockAt: 0, width: 50, height: 25)
        let resized = document.resizeImage(number: 1, source: "b.png", inHTMLBlockAt: 0, width: 50, height: 25)
        #expect(!mismatched)
        #expect(resized)
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes)
            == "<p align=\"center\"><img src=\"a.png\" class=\"x\"> <img src=\"b.png\" width=\"50\" height=\"25\"></p>\n")
    }

    /// A link or style around an image alone in its paragraph stays: the image is sized inside it, and the line, starting
    /// with its syntax, still reads as a paragraph.
    @Test
    func resizingAWrappedImageKeepsItsWrapper() {
        var document = MarkdownParser.parse(SourceBuffer("[![a](c.png)](https://example.com)\n"))
        let resized = document.resizeImage(at: 0, inLeaf: 0, width: 80, height: 40)
        let saved = MarkdownSerializer.serialize(document)
        #expect(resized)
        #expect(document.leaves[0].kind == .paragraph)
        #expect(String(utf8: saved.bytes) == "[<img src=\"c.png\" alt=\"a\" width=\"80\" height=\"40\">](https://example.com)\n")
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
    }

    /// An image alone on the first line of a longer block can't take a size there: its tag would start an HTML block
    /// that took the caption after it as HTML.
    @Test(arguments: [
        ("![shot](shot.png)\nThe caption with a [link](https://x).\n", 0, false),
        ("- ![shot](shot.png)\n  caption *here*\n", 0, false),
        ("![a](b.png)\n===\n", 0, false),
        ("# ![a](b.png)\n", 0, true),
        ("See ![a](b.png)\ncaption\n", 4, true),
        ("**![a](b.png)**\ncaption\n", 0, true),
        ("![a](b.png)\n", 0, true)
    ])
    func imagesTakeASizeOnlyWhereTheirTagReadsBack(markdown: String, offset: Int, allowed: Bool) {
        var document = MarkdownParser.parse(SourceBuffer(markdown))
        guard case .inline(let content) = document.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.canResizeImage(at: offset, in: document.leaves[0].kind) == allowed)
        let resized = document.resizeImage(at: offset, inLeaf: 0, width: 20, height: 10)
        #expect(resized == allowed)
        if allowed {
            let saved = MarkdownSerializer.serialize(document)
            #expect(!saved.isReparsed && saved.unverified.isEmpty)
        }
    }

    /// The image an HTML block's resize sizes is the one it shows, its first, however its HTML hides another before it
    /// (in `<pre>`, in an element `white-space: pre` makes code, past the depth the view reads to) or ends a `<pre>`
    /// (`<pre/>`, an element closing round it) before it.
    @Test(arguments: [
        "<div><pre><img src=\"a.png\"></pre><img src=\"a.png\"></div>\n",
        "<div style=\"white-space: pre\"><img src=\"a.png\"></div><p><img src=\"a.png\"></p>\n",
        String(repeating: "<div>", count: 256) + "<img src=\"a.png\">" + String(repeating: "</div>", count: 256) + "<p><img src=\"a.png\"></p>\n",
        "<div><pre/><img src=\"a.png\"></div>\n",
        "<div><pre>x</div><p><img src=\"a.png\"></p>\n"
    ])
    func anHTMLBlocksResizeSizesTheImageShown(html: String) throws {
        var document = MarkdownParser.parse(SourceBuffer(html))
        let display = try #require(HTMLDisplay(html: html.trimmingCharacters(in: .newlines)))
        let shown = display.document.leaves.indices.flatMap { index in
            guard case .inline(let content) = display.document.content(at: index) else {
                return [ImageSpec]()
            }
            return (0..<content.length).compactMap(content.image(at:))
        }
        #expect(shown.map(\.source) == ["a.png"])
        let resized = document.resizeImage(number: 0, source: "a.png", inHTMLBlockAt: 0, width: 9, height: 9)
        #expect(resized)
        let last = try #require(html.range(of: "<img src=\"a.png\">", options: .backwards))
        #expect(String(utf8: MarkdownSerializer.serialize(document).bytes)
            == html.replacingCharacters(in: last, with: "<img src=\"a.png\" width=\"9\" height=\"9\">"))
    }

    /// An image alone in its paragraph as a tag that can't go on one line (a value holding a line break) stays a
    /// paragraph, its tag across lines: on one line, the tag would start an HTML block, which across lines it doesn't.
    @Test(arguments: ["\n", "\r\n", "\r"])
    func aTagThatCantGoOnOneLineStaysAParagraph(lineBreak: String) {
        var document = MarkdownParser.parse(SourceBuffer("<img src=\"x.png\" alt=\"two\(lineBreak)lines\">\(lineBreak)\(lineBreak)Next\(lineBreak)"))
        #expect(document.leaves[0].kind == .paragraph)
        let resized = document.resizeImage(at: 0, inLeaf: 0, width: 30, height: 20)
        #expect(resized)
        #expect(document.leaves[0].kind == .paragraph)
        let saved = MarkdownSerializer.serialize(document)
        #expect(String(utf8: saved.bytes)
            == "<img src=\"x.png\" alt=\"two\(lineBreak)lines\" width=\"30\" height=\"20\">\(lineBreak)\(lineBreak)Next\(lineBreak)")
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
    }

    /// A dropped symlink is copied as the file it points at: its relative target would point nowhere from `assets`.
    @Test
    func aSymlinkIsCopiedAsItsFile() throws {
        let root = try TemporaryFolder()
        defer { root.cleanUp() }
        let documents = root.url.appendingPathComponent("Notes", isDirectory: true)
        try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        _ = try root.write("png", to: "Desktop/real.png")
        let link = root.url.appendingPathComponent("Desktop/link.png")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "real.png")
        let imported = try AssetImporter.importFile(link, into: documents)
        #expect(imported.source == "assets/link.png")
        let copy = documents.appendingPathComponent(imported.source)
        #expect(try FileManager.default.attributesOfItem(atPath: copy.path)[.type] as? FileAttributeType == .typeRegular)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "png")
        // A link named without an extension takes the one of the file it points at.
        let bare = root.url.appendingPathComponent("Desktop/photo")
        try FileManager.default.createSymbolicLink(atPath: bare.path, withDestinationPath: "real.png")
        #expect(try AssetImporter.importFile(bare, into: documents).source == "assets/photo.png")
    }

    @Test
    func aClaimedCopyIsClaimedBeforeItsWrittenAndNamedApart() throws {
        let root = try TemporaryFolder()
        defer { root.cleanUp() }
        let documents = root.url.appendingPathComponent("Notes", isDirectory: true)
        let member = try root.write("m", to: "Notes/map.png")
        let other = try root.write("o", to: "Notes/photo.png")
        let claim = RecordingClaim(members: [member.lastPathComponent])

        #expect(try AssetImporter.importFile(member, into: documents, claim: claim).source == "map.png")
        let copied = try AssetImporter.importFile(other, into: documents, claim: claim)
        #expect(copied.source == "assets/photo-x1.png", "Copied, as not in the share")
        let pasted = try AssetImporter.importData(Data([5]), named: "", pathExtension: "png", into: documents, claim: claim)
        #expect(pasted.source == "assets/image-x1.png")
        #expect(claim.events == [
            "claim photo-x1.png (absent)", "settle photo-x1.png (present)", "claim image-x1.png (absent)", "settle image-x1.png (present)"
        ])
    }

    /// A file beside the document whose name holds `#` or `?` is pointed at with them encoded, and resolves back to it.
    @Test(arguments: [("shot #1?.png", "shot %231%3F.png"), ("#\u{FE0F}\u{20E3} notes.png", "%23\u{FE0F}\u{20E3} notes.png")])
    func specialCharactersInALocalNameSurvive(name: String, written: String) throws {
        let root = try TemporaryFolder()
        defer { root.cleanUp() }
        let file = try root.write("x", to: "pics/" + name)
        let source = try AssetImporter.importFile(file, into: root.url).source
        #expect(Array(source.utf8) == Array(("pics/" + written).utf8))
        #expect(ImageReference(source: source, relativeTo: root.url) == .file(file.standardizedFileURL))
    }

    /// Text a tag must escape (`&`, quotes) reads back from it as written, so a resized image saves as the model holds it,
    /// and one alone in its paragraph still points at its file.
    @Test
    func escapedAttributesReadBackAfterAResize() throws {
        var inline = MarkdownParser.parse(SourceBuffer("See ![Q&A \"x\"](c.png?a=1&b=2) here\n"))
        let resizedInline = inline.resizeImage(at: 4, inLeaf: 0, width: 20, height: 10)
        let saved = MarkdownSerializer.serialize(inline)
        #expect(resizedInline)
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
        guard case .inline(let content) = MarkdownParser.parse(SourceBuffer(String(utf8: saved.bytes))).content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.image(at: 4)?.alt == "Q&A \"x\"")
        #expect(content.image(at: 4)?.source == "c.png?a=1&b=2")

        var lone = MarkdownParser.parse(SourceBuffer("![x](img/Tom&Jerry.png)\n"))
        let resizedLone = lone.resizeImage(at: 0, inLeaf: 0, width: 20, height: 10)
        #expect(resizedLone)
        guard case .text(let html) = lone.content(at: 0), let display = HTMLDisplay(html: html),
              case .inline(let shown) = display.document.content(at: 0) else {
            Issue.record("Expected an HTML block showing the image")
            return
        }
        #expect(shown.image(at: 0)?.source == "img/Tom&Jerry.png")
    }

    /// A task item's box has to start a paragraph, so an image alone in one can't become an HTML block.
    @Test
    func aLoneImageInATaskItemKeepsItsSize() {
        var task = MarkdownParser.parse(SourceBuffer("- [ ] ![a](b.png)\n"))
        let bullet = MarkdownParser.parse(SourceBuffer("- ![a](b.png)\n"))
        #expect(task.opensTaskItem(at: 0))
        let resized = task.resizeImage(at: 0, inLeaf: 0, width: 20, height: 10)
        #expect(!resized)
        guard case .inline(let content) = bullet.content(at: 0) else {
            Issue.record("Expected inline content")
            return
        }
        #expect(content.canResizeImage(at: 0, in: .paragraph, opensTaskItem: bullet.opensTaskItem(at: 0)))
    }

    /// A title over two lines stays on the tag's one line, so the resized image still reads back as the HTML block made.
    @Test
    func aTitleOverTwoLinesKeepsTheTagOnOne() {
        var document = MarkdownParser.parse(SourceBuffer("![a](a.png \"multi\nline title\")\n"))
        let resized = document.resizeImage(at: 0, inLeaf: 0, width: 20, height: 10)
        let saved = MarkdownSerializer.serialize(document)
        #expect(resized)
        #expect(String(utf8: saved.bytes) == "<img src=\"a.png\" alt=\"a\" title=\"multi&#10;line title\" width=\"20\" height=\"10\">\n")
        #expect(!saved.isReparsed && saved.unverified.isEmpty)
    }
}

/// Records what `AssetImporter` asks of a claim, and whether the file was there then.
private final class RecordingClaim: AssetClaim {
    let members: Set<String>
    private let recorded = Mutex<[String]>([])

    init(members: Set<String>) {
        self.members = members
    }

    var events: [String] {
        recorded.withLock(\.self)
    }

    func holds(_ file: URL) -> Bool {
        members.contains(file.lastPathComponent)
    }

    func nameSuffix() -> String? {
        "x1"
    }

    func reserves(_ file: URL) -> Bool {
        false
    }

    func claim(_ file: URL) {
        record("claim", file)
    }

    func settle(_ file: URL) {
        record("settle", file)
    }

    private func record(_ event: String, _ file: URL) {
        let state = FileManager.default.fileExists(atPath: file.path) ? "present" : "absent"
        recorded.withLock { $0.append("\(event) \(file.lastPathComponent) (\(state))") }
    }
}
