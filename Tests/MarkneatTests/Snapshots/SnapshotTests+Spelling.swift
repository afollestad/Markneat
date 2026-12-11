import AppKit
@testable import MarkneatEditor
@testable import MarkneatKit
import MarkneatTestSupport
import Testing

@testable import Markneat

/// The rendered view checks spelling as the app's settings say. It hosts a window, which in this target only this
/// suite's tests may do.
extension SnapshotTests {
    /// A paragraph checks spelling by default, and stops once the setting is turned off; its context menu's toggles turn
    /// the settings over.
    @Test
    @MainActor
    func theRenderedViewChecksSpellingAsTheSettingSays() async throws {
        let hosted = try await HostedWorkspace(files: ["Note.md": "Some brwn text.\n"], open: "Note.md")
        defer { hosted.close() }
        let list = try await hosted.list()
        let block = try #require(list.engine.mounted.values.first { $0.leaf == 0 }?.view.textBlock)
        let settings = hosted.app.services.settings
        #expect(block.isContinuousSpellCheckingEnabled)
        settings.update { $0.checksSpelling = false }
        #expect(await hosted.settle { !block.isContinuousSpellCheckingEnabled })
        block.toggleContinuousSpellChecking(nil)
        #expect(await hosted.settle { settings.settings.checksSpelling && block.isContinuousSpellCheckingEnabled })
        block.toggleGrammarChecking(nil)
        #expect(await hosted.settle { settings.settings.checksGrammar && block.isGrammarCheckingEnabled })
        settings.update { $0.checksGrammar = false }
        #expect(await hosted.settle { !block.isGrammarCheckingEnabled })
        await hosted.window.deactivate()
    }
}
