import SwiftUI
import Testing

@testable import Markneat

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
}
