import AppKit
import MarkneatEditor
import MarkneatKit

extension EditorTheme {
    /// The rendered view's look as Settings ▸ Appearance sets it, in the app's accent.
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
