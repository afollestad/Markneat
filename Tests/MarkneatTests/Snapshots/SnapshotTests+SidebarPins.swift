import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

/// The sidebar's Pinned section above the folders, or above the notes the tag filters list.
extension SnapshotTests {
    @Test
    @MainActor
    func sidebarPinnedNotes() async throws {
        let notes = try await FieldNotes()
        defer { notes.cleanUp() }
        notes.window.setPinned(true, "Journal/2026.md")
        notes.window.setPinned(true, "Reading List.md")

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarPinnedNotesFilteredByTags() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        notes.window.setFiltering(true, by: "travel")
        notes.window.setPinned(true, "Journal/2026.md")

        assertBothAppearances(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }

    @Test
    @MainActor
    func sidebarEveryFilteredNotePinned() async throws {
        let notes = try await FieldNotes(tagged: true)
        defer { notes.cleanUp() }
        notes.window.setFiltering(true, by: "travel")
        for note in notes.window.filteredFiles() {
            notes.window.setPinned(true, note.relativePath)
        }

        assertMacSnapshot(SidebarView(model: notes.window), size: CGSize(width: 260, height: 340))
        await notes.window.deactivate()
    }
}
