import MarkneatKit

/// View ▸ Zoom In, Zoom Out, and Actual Size: the text a point larger or smaller, within `AppSettings.textSizeRange`, or
/// back to its default. A setting like any other, so it reaches every window and syncs.
extension SettingsStore {
    package func zoomIn() {
        update { $0.textSize += 1 }
    }

    package func zoomOut() {
        update { $0.textSize -= 1 }
    }

    package func resetZoom() {
        update { $0.textSize = AppSettings.defaultTextSize }
    }
}
