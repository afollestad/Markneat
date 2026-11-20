import AppKit
import MarkneatEditor
import MarkneatKit

extension EditorTheme {
    /// The rendered view's look as Settings ▸ Appearance sets it, in the app's accent. A view that keeps the theme it
    /// builds also reads `InstalledFonts.generation` (as `WorkspaceWindowModel.editorTheme(accent:)` does), so it builds
    /// one again as fonts are installed or removed; this alone never would.
    init(_ settings: AppSettings, accent: NSColor) {
        self.init(
            textSize: settings.textSize,
            accent: accent,
            bodyFont: settings.bodyFont,
            headingFont: settings.headingFont,
            codeFont: settings.codeFont,
            lineSpacing: settings.lineSpacing,
            columnWidth: settings.columnWidth == .readable ? EditorMetrics.readableColumnWidth : nil
        )
    }
}
