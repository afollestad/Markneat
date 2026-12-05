import Foundation
import Testing

@testable import MarkneatKit

/// An exported page's style sheet follows its look: the fonts, size, spacing, and column, and the accent in light and dark.
struct ExportStyleTests {
    private static func look(columnWidth: CGFloat? = 720) -> ExportStyle.Look {
        ExportStyle.Look(
            textSize: 17,
            lineSpacing: 0.5,
            columnWidth: columnWidth,
            bodyFont: .newYork,
            headingFont: .system,
            codeFont: .family("Fira \"Code\""),
            accent: ExportStyle.Accent(light: "#0000ff", dark: "#ff0000")
        )
    }

    @Test
    func styleSheetsFollowTheLook() {
        let css = ExportStyle.css(for: Self.look())
        #expect(css.contains("--accent: #0000ff;") && css.contains("--accent: #ff0000;"))
        #expect(css.contains("font-size: 17px;") && css.contains("line-height: 1.7;") && css.contains("max-width: 720px;"))
        #expect(css.contains("font-family: \"New York\", ui-serif"))
        #expect(css.contains("font-family: \"Fira \\\"Code\\\"\", ui-monospace"))
        // As the editor spaces them: 0.15 em of body text between a heading's lines, 0.2 between code's.
        #expect(css.contains("h1 { font-size: 1.9em; font-weight: 700; line-height: 1.279; }"))
        #expect(css.contains("h5 { font-size: 1em; font-weight: 600; line-height: 1.35; }"))
        #expect(css.contains("line-height: 1.427;"))
        // A footnote's marker is sized as the editor's, and never spreads its line.
        #expect(css.contains("sup.footnote-ref { font-size: 0.7em; line-height: 0; }"))
        #expect(!ExportStyle.css(for: Self.look(columnWidth: nil)).contains("max-width: 720px"))
    }

    @Test
    func settingsGiveTheirLook() {
        var settings = AppSettings()
        settings.textSize = 18
        settings.lineSpacing = 0.4
        settings.headingFont = .newYork
        settings.columnWidth = .full
        let look = ExportStyle.Look(settings, accent: .fallback)
        #expect(look == ExportStyle.Look(
            textSize: 18,
            lineSpacing: 0.4,
            columnWidth: nil,
            bodyFont: .system,
            headingFont: .newYork,
            codeFont: .system,
            accent: ExportStyle.Accent(light: "#c22232", dark: "#c22232")
        ))
        #expect(ExportStyle.Look(AppSettings(), accent: .fallback).columnWidth == 720)
    }

    @Test
    func accentsAreWrittenAsHex() {
        #expect(ExportStyle.Accent.hex(red: 0.759, green: 0.133, blue: 0.196) == "#c22232")
        #expect(ExportStyle.Accent.hex(red: 1.2, green: -0.5, blue: 0.5) == "#ff0080")
    }
}
