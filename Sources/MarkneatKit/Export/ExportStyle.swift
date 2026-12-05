import Foundation

/// An exported page's style sheet (File ▸ Export as HTML…), from the rendered view's look: its fonts, text size, line
/// spacing, column width, and accent, with the gaps between blocks from `EditorMetrics`, so the page reads as the
/// document does here. Light or dark follows the reader's appearance, through `prefers-color-scheme`.
public enum ExportStyle {
    /// What a style sheet is made from, as plain values: the rendered view's theme (`MarkneatEditor`'s `EditorTheme`)
    /// without its AppKit fonts and color.
    public struct Look: Sendable, Equatable {
        /// The body text size, in points.
        public var textSize: CGFloat
        /// Space between the lines of body text, in em.
        public var lineSpacing: CGFloat
        /// The column's widest, in points, or `nil` for the page's whole width.
        public var columnWidth: CGFloat?
        public var bodyFont: FontChoice
        public var headingFont: FontChoice
        public var codeFont: FontChoice
        public var accent: Accent

        public init(
            textSize: CGFloat,
            lineSpacing: CGFloat,
            columnWidth: CGFloat?,
            bodyFont: FontChoice,
            headingFont: FontChoice,
            codeFont: FontChoice,
            accent: Accent
        ) {
            self.textSize = textSize
            self.lineSpacing = lineSpacing
            self.columnWidth = columnWidth
            self.bodyFont = bodyFont
            self.headingFont = headingFont
            self.codeFont = codeFont
            self.accent = accent
        }

        /// The look Settings ▸ Appearance sets, in `accent`.
        public init(_ settings: AppSettings, accent: Accent) {
            self.init(
                textSize: settings.textSize,
                lineSpacing: settings.lineSpacing,
                columnWidth: settings.columnWidth.points,
                bodyFont: settings.bodyFont,
                headingFont: settings.headingFont,
                codeFont: settings.codeFont,
                accent: accent
            )
        }
    }

    /// The accent, as CSS colors for the light and dark appearances.
    public struct Accent: Sendable, Equatable {
        public var light: String
        public var dark: String

        public init(light: String, dark: String) {
            self.light = light
            self.dark = dark
        }

        /// Markneat's own crimson in both appearances, for a color that can't be resolved.
        public static let fallback = Accent(light: fallbackHex, dark: fallbackHex)
        public static let fallbackHex = "#c22232"

        /// sRGB components, each from 0 through 1, as `#rrggbb`.
        public static func hex(red: CGFloat, green: CGFloat, blue: CGFloat) -> String {
            let parts = [red, green, blue].map { Int(($0 * 255).rounded()) }
            return "#" + parts.map { String(format: "%02x", min(max($0, 0), 255)) }.joined()
        }
    }

    public static func css(for look: Look) -> String {
        palette(accent: look.accent) + text(look) + blocks(look)
    }

    /// The colors, light and dark.
    private static func palette(accent: Accent) -> String {
        """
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
    private static func text(_ look: Look) -> String {
        let headings = EditorMetrics.headingScales.enumerated().map { level, scale in
            let line = number(lineHeight(scale: scale, spacing: EditorMetrics.headingLineSpacing))
            return "h\(level + 1) { font-size: \(number(scale))em; font-weight: \(level < 2 ? 700 : 600); line-height: \(line); }"
        }
        let column = look.columnWidth.map { "max-width: \(number($0))px;" } ?? ""
        return """
            html { background: var(--background); }
            body {
              margin: 0; color: var(--text); -webkit-text-size-adjust: 100%;
              font-family: \(family(look.bodyFont, fallback: system)); font-size: \(number(look.textSize))px;
              line-height: \(number(lineHeight(scale: 1, spacing: look.lineSpacing)));
            }
            main { \(column) margin: 0 auto; padding: \(number(EditorMetrics.documentTopPadding))em \(number(EditorMetrics.columnMargin))px \
            \(number(EditorMetrics.documentBottomPadding))em; }
            main > :first-child { margin-top: 0; }
            p, ul, ol, blockquote, pre, table, hr { margin: 0 0 \(number(EditorMetrics.paragraphGap))em; }
            h1, h2, h3, h4, h5, h6 {
              font-family: \(family(look.headingFont, fallback: system));
              margin: \(number(EditorMetrics.headingPrecedingGap))em 0 \(number(EditorMetrics.headingFollowingGap))em;
            }
            \(headings.joined(separator: "\n"))
            """
    }

    /// Links, code, quotes, lists, tables, rules, and images.
    private static func blocks(_ look: Look) -> String {
        """
            a { color: var(--accent); }
            code, pre { font-family: \(family(look.codeFont, fallback: monospace)); font-size: \(number(EditorMetrics.codeScale))em; }
            pre {
              background: var(--panel); padding: 0.8em 1em; border-radius: 6px; overflow-x: auto;
              line-height: \(number(lineHeight(scale: EditorMetrics.codeScale, spacing: EditorMetrics.codeLineSpacing)));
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
            sup.footnote-ref { font-size: \(number(EditorMetrics.footnoteScale))em; line-height: 0; }
            .footnote-ref a, a.footnote-backref { text-decoration: none; }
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
}
