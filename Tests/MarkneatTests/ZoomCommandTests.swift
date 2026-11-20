import MarkneatKit
import Testing

@testable import Markneat

/// View ▸ Zoom In, Zoom Out, and Actual Size, as the menu runs them (`SettingsStore+Zoom.swift`).
@MainActor
struct ZoomCommandTests {
    /// View ▸ Zoom In and Zoom Out step the text size a point, stopping at its range's ends, where they change nothing
    /// (no edit to sync); Actual Size puts it back.
    @Test
    func zoomStepsTheTextSizeWithinItsRange() {
        let app = TestApp()
        defer { app.cleanUp() }
        let store = app.services.settings
        store.zoomIn()
        #expect(store.settings.textSize == AppSettings.defaultTextSize + 1)
        #expect(store.settings.editedAt[.textSize] != nil)
        for _ in 0..<40 {
            store.zoomIn()
        }
        #expect(store.settings.textSize == AppSettings.textSizeRange.upperBound)
        let stamped = store.settings.editedAt[.textSize]
        store.zoomIn()
        #expect(store.settings.editedAt[.textSize] == stamped)
        for _ in 0..<40 {
            store.zoomOut()
        }
        #expect(store.settings.textSize == AppSettings.textSizeRange.lowerBound)
        store.resetZoom()
        #expect(store.settings.textSize == AppSettings.defaultTextSize)
    }
}
