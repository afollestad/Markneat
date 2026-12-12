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
    init(_ color: PlatformColor) {
        self.init(light: Self.hex(color, dark: false), dark: Self.hex(color, dark: true))
    }

    /// `color` in the light or dark appearance, as `#rrggbb`.
    private static func hex(_ color: PlatformColor, dark: Bool) -> String {
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let components = color.cgColor(dark: dark).converted(to: sRGB, intent: .defaultIntent, options: nil)?.components,
              components.count >= 3 else {
            return fallbackHex
        }
        return hex(red: components[0], green: components[1], blue: components[2])
    }
}
