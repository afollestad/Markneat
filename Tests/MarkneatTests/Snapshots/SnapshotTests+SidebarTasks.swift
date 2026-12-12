import AppKit
import MarkneatSnapshotSupport
import MarkneatTestSupport
import SwiftUI
import Testing

@testable import Markneat
@testable import MarkneatKit
@testable import MarkneatUI

/// The sidebar's rows with how many of their notes' tasks are checked.
extension SnapshotTests {
    /// Ideas has a task left; every one of Styles' is checked.
    @Test
    @MainActor
    func sidebarRowsWithTasks() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        let done = FieldNotes.styles.replacingOccurrences(of: "- [ ] One still to do", with: "- [x] One done as well")
        try notes.folder.write(done, to: "Field Notes/Styles.md")
        await notes.window.readSummaries()

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 300))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarRowPreviewWithTasks() {
        let content = SidebarRowPreviewContent(
            name: "Groceries",
            summary: FileSummary(path: "Groceries.md", state: .text("What to pick up on Saturday."), tasks: TaskProgress(done: 4, total: 4)),
            tags: FileTags(tags: ["errands", "weekend"])
        )

        assertBothAppearances(SidebarRowPreview(content: content, accent: SnapshotAccent.color), size: CGSize(width: 300, height: 130))
    }
}
