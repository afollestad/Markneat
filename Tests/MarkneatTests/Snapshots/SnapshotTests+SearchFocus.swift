import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// Where the keyboard goes when a search match opens in the window.
extension SnapshotTests {
    /// A match whose text is gone from the file already open gives the keyboard back to the caret the person had there,
    /// rather than moving it to the file's start.
    @Test
    @MainActor
    func aSearchMatchGoneFromTheOpenFileKeepsItsCaret() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n\nBeta.\n"], open: "A.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        list.engine.placeCaret(at: DocumentPosition(index: 1, offset: 2))
        #expect(await hosted.settle { hosted.host.firstResponder is TextBlockView })
        let gone = WorkspaceSearchMatch(id: 0, line: 0, preview: "Zebra.", highlight: 0..<5, sourceRange: 0..<5)

        await hosted.window.openSearchMatch(gone, in: WorkspaceSearchResult(path: "A.md", query: "zebra", matches: [gone], isTruncated: false))
        #expect(await hosted.settle { list.engine.caretPosition() == DocumentPosition(index: 1, offset: 2) })
        await hosted.window.deactivate()
    }
}
