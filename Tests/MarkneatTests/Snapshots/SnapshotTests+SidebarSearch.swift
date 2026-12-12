import AppKit
@testable import MarkneatUI
import Testing

@testable import Markneat

extension SnapshotTests {
    /// The results replace the files as the first letter is typed, the field the same one, still taking the rest.
    @Test
    @MainActor
    func typingInTheSidebarSearchKeepsTheKeyboardThere() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
        #expect(hosted.host.makeFirstResponder(search))
        let editor = try #require(search.currentEditor() as? NSTextView)

        editor.insertText("A", replacementRange: editor.selectedRange())
        #expect(await hosted.settle { hosted.window.searchQuery == "A" })
        // Long enough for the results to replace the files.
        _ = await hosted.settle { false }
        #expect(search.window === hosted.host)
        #expect(hosted.searchFieldHasKeyboard)
        #expect(search.currentEditor() === hosted.host.firstResponder)
        await hosted.window.deactivate()
    }

    @Test
    @MainActor
    func findInWorkspaceShowsTheHiddenSidebarsSearchWithTheKeyboard() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        hosted.window.columnVisibility = .detailOnly
        let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })
        #expect(await hosted.settle { search.isHiddenOrHasHiddenAncestor })

        hosted.window.findInWorkspace()
        #expect(await hosted.settle { hosted.searchFieldHasKeyboard })
        await hosted.window.deactivate()
    }

    /// Set elsewhere, as when the window shows another workspace.
    @Test
    @MainActor
    func theSidebarSearchFieldShowsTheQuery() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "Alpha.\n"], open: "A.md")
        defer { hosted.close() }
        let search = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSSearchField.self, in: $0) })

        hosted.window.searchQuery = "Alp"
        #expect(await hosted.settle { search.stringValue == "Alp" })
        hosted.window.searchQuery = ""
        #expect(await hosted.settle { search.stringValue.isEmpty })
        await hosted.window.deactivate()
    }
}
