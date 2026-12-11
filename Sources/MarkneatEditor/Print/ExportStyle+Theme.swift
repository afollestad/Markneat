import AppKit
import MarkneatEditorCore
import MarkneatKit

extension ExportStyle {
    /// The style sheet for the rendered view's `theme`, so an exported page reads as the document does here.
    public static func css(for theme: EditorTheme) -> String {
        css(for: Look(theme))
    }
}

extension ExportStyle.Look {
    /// `theme`'s look as plain values, its accent as it resolves in each appearance.
    init(_ theme: EditorTheme) {
        self.init(
            textSize: theme.textSize,
            lineSpacing: theme.lineSpacing,
            columnWidth: theme.columnWidth,
            bodyFont: theme.bodyFontChoice,
            headingFont: theme.headingFontChoice,
            codeFont: theme.codeFontChoice,
            accent: ExportStyle.Accent(theme.accent)
        )
    }
}

extension ExportStyle.Accent {
    /// `color` as it resolves in the light and dark appearances: a dynamic color (the app's accent) differs between them.
    init(_ color: NSColor) {
        self.init(light: Self.hex(color, in: .aqua), dark: Self.hex(color, in: .darkAqua))
    }

    /// `color` in `appearance`, as `#rrggbb`.
    private static func hex(_ color: NSColor, in appearance: NSAppearance.Name) -> String {
        var resolved: NSColor?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let resolved else {
            return fallbackHex
        }
        return hex(red: resolved.redComponent, green: resolved.greenComponent, blue: resolved.blueComponent)
    }
}
