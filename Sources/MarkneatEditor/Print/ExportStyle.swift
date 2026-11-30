import AppKit
import MarkneatKit

/// An exported page's style sheet (File ▸ Export as HTML…), from the rendered view's theme: its fonts, text size, line
/// spacing, column width, and accent, with the gaps between blocks from `EditorMetrics`, so the page reads as the
/// document does here. Light or dark follows the reader's appearance, through `prefers-color-scheme`.
public enum ExportStyle {
    public static func css(for theme: EditorTheme) -> String {
        palette(accent: theme.accent) + text(theme) + blocks(theme)
    }

    /// The colors, light and dark.
    private static func palette(accent color: NSColor) -> String {
        let accent = (light: hex(color, in: .aqua), dark: hex(color, in: .darkAqua))
        return """
            :root {
              color-scheme: light dark;
              --text: #1d1d1f; --secondary: #6e6e73; --background: #ffffff;
              --panel: rgba(0, 0, 0, 0.045); --rule: rgba(0, 0, 0, 0.14); --accent: \(accent.light);
            }
            @media (prefers-color-scheme: dark) {
              :root {
                --text: #f5f5f7; --secondary: #98989d; --background: #1e1e1e;
                --panel: rgba(255, 255, 255, 0.07); --rule: rgba(255, 255, 255, 0.18); --accent: \(accent.dark);
              }
            }
            """
    }

    /// The column, its text, and headings.
    private static func text(_ theme: EditorTheme) -> String {
        let headings = EditorTheme.headingScales.enumerated().map { level, scale in
            let line = number(lineHeight(scale: scale, spacing: EditorMetrics.headingLineSpacing))
            return "h\(level + 1) { font-size: \(number(scale))em; font-weight: \(level < 2 ? 700 : 600); line-height: \(line); }"
        }
        let column = theme.columnWidth.map { "max-width: \(number($0))px;" } ?? ""
        return """
            html { background: var(--background); }
            body {
              margin: 0; color: var(--text); -webkit-text-size-adjust: 100%;
              font-family: \(family(theme.bodyFontChoice, fallback: system)); font-size: \(number(theme.textSize))px;
              line-height: \(number(lineHeight(scale: 1, spacing: theme.lineSpacing)));
            }
            main { \(column) margin: 0 auto; padding: \(number(EditorMetrics.documentTopPadding))em \(number(EditorMetrics.columnMargin))px \
            \(number(EditorMetrics.documentBottomPadding))em; }
            main > :first-child { margin-top: 0; }
            p, ul, ol, blockquote, pre, table, hr { margin: 0 0 \(number(EditorMetrics.paragraphGap))em; }
            h1, h2, h3, h4, h5, h6 {
              font-family: \(family(theme.headingFontChoice, fallback: system));
              margin: \(number(EditorMetrics.headingPrecedingGap))em 0 \(number(EditorMetrics.headingFollowingGap))em;
            }
            \(headings.joined(separator: "\n"))
            """
    }

    /// Links, code, quotes, lists, tables, rules, and images.
    private static func blocks(_ theme: EditorTheme) -> String {
        """
            a { color: var(--accent); }
            code, pre { font-family: \(family(theme.codeFontChoice, fallback: monospace)); font-size: \(number(EditorTheme.codeScale))em; }
            pre {
              background: var(--panel); padding: 0.8em 1em; border-radius: 6px; overflow-x: auto;
              line-height: \(number(lineHeight(scale: EditorTheme.codeScale, spacing: EditorMetrics.codeLineSpacing)));
            }
            pre code { font-size: 1em; }
            :not(pre) > code { background: var(--panel); padding: 0.1em 0.3em; border-radius: 4px; }
            blockquote {
              margin-left: 0; padding-left: \(number(EditorMetrics.quoteIndent - EditorMetrics.quoteBarWidth))em;
              border-left: \(number(EditorMetrics.quoteBarWidth))em solid var(--rule); color: var(--secondary);
            }
            ul, ol { padding-left: \(number(EditorMetrics.listIndent))em; }
            li + li { margin-top: \(number(EditorMetrics.listItemGap))em; }
            li > p, li > ul, li > ol { margin-bottom: \(number(EditorMetrics.listItemGap))em; }
            input[type="checkbox"] { accent-color: var(--accent); margin: 0 0.4em 0 0; }
            li:has(> input[type="checkbox"]) { list-style: none; }
            li > input[type="checkbox"]:first-child { margin-left: -1.3em; }
            table { border-collapse: collapse; }
            th, td {
              border: 1px solid var(--rule);
              padding: \(number(EditorMetrics.tableCellVerticalPadding))em \(number(EditorMetrics.tableCellSidePadding))em;
            }
            th { background: var(--panel); }
            hr { border: 0; border-top: 1px solid var(--rule); }
            img { max-width: 100%; height: auto; }

            """
    }

    private static let system = "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"
    private static let monospace = "ui-monospace, \"SF Mono\", Menlo, monospace"

    /// A CSS font stack for `choice`: the family first, when it's one, then the system's.
    private static func family(_ choice: FontChoice, fallback: String) -> String {
        switch choice {
        case .system:
            fallback
        case .newYork:
            fallback == monospace ? fallback : "\"New York\", ui-serif, Georgia, serif"
        case .family(let name):
            "\"" + name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\", " + fallback
        }
    }

    /// A CSS line height for text `scale` em tall whose lines the editor spaces `spacing` em of body text apart
    /// (`EditorMetrics`): in the text's own em, as CSS reads one, a line being 1.2 of them, as estimates take it
    /// (`BlockEstimator`).
    private static func lineHeight(scale: CGFloat, spacing: CGFloat) -> CGFloat {
        1.2 + spacing / scale
    }

    /// `value` as CSS writes a number: no trailing zeros.
    private static func number(_ value: CGFloat) -> String {
        let rounded = (value * 1_000).rounded() / 1_000
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(Double(rounded))
    }

    /// `color` in `appearance`, as `#rrggbb`.
    private static func hex(_ color: NSColor, in appearance: NSAppearance.Name) -> String {
        var resolved: NSColor?
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let resolved else {
            return "#c22232"
        }
        let parts = [resolved.redComponent, resolved.greenComponent, resolved.blueComponent].map { Int(($0 * 255).rounded()) }
        return "#" + parts.map { String(format: "%02x", min(max($0, 0), 255)) }.joined()
    }
}
