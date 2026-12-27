import AppKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit

/// The sidebar's rows with their notes' tags.
extension SnapshotTests {
    /// Tags show under the summary, as many as fit, then how many more.
    @Test
    @MainActor
    func sidebarTaggedRows() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }

    /// The whole summary wraps, and every tag shows, on as many lines as it takes.
    @Test
    @MainActor
    func sidebarRowPreview() {
        let content = SidebarRowPreviewContent(
            name: "Ideas",
            summary: FileSummary(
                path: "Ideas.md",
                state: .text("Plans for a slow summer: a bread to learn, a coast to walk, and the books to bring along.")
            ),
            tags: FileTags(tags: ["ideas", "someday", "baking", "travel", "reading", "a-much-longer-tag", "summer"])
        )

        assertBothAppearances(SidebarRowPreview(content: content, accent: SnapshotAccent.color), size: CGSize(width: 300, height: 150))
    }

    /// The notes carrying the tag, from every folder, under the tags filtered by.
    @Test
    @MainActor
    func sidebarFilteredByTags() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        notes.window.setFiltering(true, by: "travel")

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarFilteredWithNoMatches() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        notes.window.setFiltering(true, by: "travel")
        notes.window.setFiltering(true, by: "books")

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarSearchFilteredWithNoResults() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        let window = notes.window
        window.setFiltering(true, by: "travel")
        window.searchQuery = "struck"
        await notes.app.clock.waitForSleepers(1)
        notes.app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }
        #expect(window.searchResults.isEmpty)

        assertBothAppearances(SidebarView(model: window), size: CGSize(width: 260, height: 340))
        await window.deactivate()
    }

    /// The filtered state's twin, which offers nothing to clear.
    @Test
    @MainActor
    func sidebarSearchWithNoResults() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        let window = notes.window
        window.searchQuery = "nowhere to be found"
        await notes.app.clock.waitForSleepers(1)
        notes.app.clock.advance(by: WorkspaceWindowModel.searchDelay)
        try await waitUntil { !window.isSearching }

        assertBothAppearances(SidebarSearchResults(model: window), size: CGSize(width: 260, height: 220))
        await window.deactivate()
    }

    @Test
    @MainActor
    func sidebarTagPicker() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        notes.window.setFiltering(true, by: "travel")

        assertBothAppearances(SidebarTagPicker(model: notes.window), size: CGSize(width: 240, height: 230))
        await notes.window.deactivate()
    }

    /// Tags…, from a note's menu: its tags, then the field and the workspace's others.
    @Test
    @MainActor
    func sidebarNoteTags() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }

        let tags = SidebarNoteTags(path: "Reading List.md", model: notes.window, isCompact: true)
        assertBothAppearances(tags, size: CGSize(width: 264, height: 170), fieldFont: .callout)
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarTagPickerWithNoTags() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        _ = await notes.window.fileIndexSettled()
        await notes.window.tagIndex?.settled()

        assertBothAppearances(SidebarTagPicker(model: notes.window), size: CGSize(width: 240, height: 120))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func theListKeepsTheKeyboardAsTheTagFiltersComeAndGo() async throws {
        let hosted = try await HostedWorkspace(files: ["A.md": "---\ntags: [travel]\n---\n\nAlpha.\n"], open: "A.md")
        defer { hosted.close() }
        let table = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSTableView.self, in: $0) })
        #expect(hosted.host.makeFirstResponder(table))
        _ = await hosted.window.fileIndexSettled()
        await hosted.window.tagIndex?.settled()

        hosted.window.setFiltering(true, by: "travel")
        _ = await hosted.settle { false }
        #expect(hosted.window.filteredFiles().map(\.relativePath) == ["A.md"])
        #expect(hosted.host.firstResponder === table)
        hosted.window.clearTagFilters()
        _ = await hosted.settle { false }
        #expect(hosted.host.firstResponder === table)
        await hosted.window.deactivate()
    }

    @Test
    @MainActor
    func theListStartsAtTheTopAsTheTagFiltersComeAndGo() async throws {
        var files: [String: String] = [:]
        for index in 0..<60 {
            files["Note \(index).md"] = "Note.\n"
            files["Tagged \(index).md"] = "---\ntags: [travel\(index < 30 ? ", books" : "")]\n---\n\nTagged.\n"
        }
        let hosted = try await HostedWorkspace(files: files, open: "Note 0.md")
        defer { hosted.close() }
        let table = try #require(hosted.host.contentView.flatMap { HostedWorkspace.find(NSTableView.self, in: $0) })
        let scrollView = try #require(table.enclosingScrollView)
        let top = { -scrollView.contentInsets.top }
        _ = await hosted.window.fileIndexSettled()
        await hosted.window.tagIndex?.settled()
        #expect(await hosted.settle { table.numberOfRows > 100 && hosted.window.tagIndex?.isComplete == true })
        table.scrollRowToVisible(table.numberOfRows - 1)
        #expect(scrollView.contentView.bounds.minY > top() + 100)

        hosted.window.setFiltering(true, by: "travel")
        // Long enough to stay scrolled where the files were.
        #expect(await hosted.settle { table.numberOfRows == 60 })
        #expect(abs(scrollView.contentView.bounds.minY - top()) < 1)

        table.scrollRowToVisible(table.numberOfRows - 1)
        hosted.window.setFiltering(true, by: "books")
        #expect(await hosted.settle { table.numberOfRows == 30 })
        #expect(abs(scrollView.contentView.bounds.minY - top()) < 1)

        table.scrollRowToVisible(table.numberOfRows - 1)
        hosted.window.clearTagFilters()
        #expect(await hosted.settle { table.numberOfRows > 100 })
        #expect(abs(scrollView.contentView.bounds.minY - top()) < 1)
        await hosted.window.deactivate()
    }
}
