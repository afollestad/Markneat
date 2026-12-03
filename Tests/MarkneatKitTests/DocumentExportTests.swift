import Foundation
import Testing

@testable import MarkneatKit

/// What exports leave out of a document: front matter, which print and PDF drop through `removingFrontMatter()` and
/// HTML export never renders.
struct DocumentExportTests {
    static let withFrontMatter = "---\ntitle: Kyoto\ntags: [travel]\n---\n\n# Kyoto in November\n\n- Temples\n- Gardens\n"

    /// The front matter goes, and every block after it stays as it was.
    @Test
    func removingFrontMatterKeepsEveryBlockAfterIt() {
        let document = MarkdownParser.parse(SourceBuffer(Self.withFrontMatter))
        let removed = document.removingFrontMatter()
        #expect(document.leaves.first?.kind == .frontMatter)
        #expect(removed.leaves.count == document.leaves.count - 1)
        for index in removed.leaves.indices {
            #expect(removed.leaves[index].kind == document.leaves[index + 1].kind)
            #expect(removed.displayText(at: index) == document.displayText(at: index + 1))
        }
    }

    /// A document without front matter comes back as it was, an opening `---` divider included.
    @Test(arguments: ["# Kyoto\n\nText\n", "---\n\n# Kyoto\n"])
    func removingFrontMatterLeavesADocumentWithoutItAlone(_ source: String) {
        let document = MarkdownParser.parse(SourceBuffer(source))
        #expect(document.leaves.first?.kind != .frontMatter)
        #expect(document.removingFrontMatter().leaves.isIdentical(to: document.leaves))
    }

    @Test
    func aDocumentOfFrontMatterAloneLeavesNothing() {
        let document = MarkdownParser.parse(SourceBuffer("---\ntitle: Kyoto\n---\n"))
        #expect(document.leaves.count == 1)
        #expect(document.removingFrontMatter().leaves.isEmpty)
    }

    /// An exported page shows none of the front matter, only what follows it.
    @Test
    func exportedPagesLeaveOutFrontMatter() {
        let document = MarkdownParser.parse(SourceBuffer(Self.withFrontMatter))
        let page = HTMLExporter.page(of: document, title: "Kyoto", css: "", imagesIn: nil, assetsFolder: "Kyoto_files")
        #expect(!page.html.contains("title: Kyoto"))
        #expect(!page.html.contains("travel"))
        #expect(!page.html.contains("<hr>"))
        #expect(page.html.contains("<h1>Kyoto in November</h1>"))
    }
}
