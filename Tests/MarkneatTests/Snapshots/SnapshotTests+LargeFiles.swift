import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
@testable import MarkneatUI
import Testing

@testable import Markneat

/// A large file in its window: its start showing while the rest parses, then the whole of it. It hosts a window, which in
/// this target only this suite's tests may do.
extension SnapshotTests {
    /// Once the rest has parsed, the rendered view shows the whole file, where it showed the file's start: the pane read
    /// the document and whether it was whole from two views, and could pass the gone preview (`nil`) as the file.
    @Test
    @MainActor
    func aLargeFileShowsWholeOnceItsStartHasShown() async throws {
        let text = (0..<300).map { "Paragraph \($0)." }.joined(separator: "\n\n") + "\n"
        let (release, releasing) = AsyncStream.makeStream(of: Void.self)
        let hosted = try await HostedWorkspace(files: ["Long.md": text], open: "Long.md") { session in
            session.parsePreview = { MarkdownParser.preview(of: $0, thresholdBytes: 0, bytes: 512) }
            session.parseRest = { source, preview in
                for await _ in release {}
                return MarkdownParser.parse(source, continuing: preview)
            }
        }
        defer {
            releasing.finish()
            hosted.close()
        }
        let list = try await hosted.list()
        #expect(await hosted.settle { list.engine.document != nil && !list.isComplete })

        releasing.finish()
        let session = try #require(hosted.window.document?.session)
        try await waitUntil { session.phase == .ready }
        #expect(await hosted.settle { list.isComplete && list.engine.document?.leaves.count == 300 })
        #expect(list.engine.mounted.isEmpty == false)
        await hosted.window.deactivate()
    }
}
