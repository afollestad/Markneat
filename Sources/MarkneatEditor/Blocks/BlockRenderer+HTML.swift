import AppKit
import MarkneatKit

/// An HTML block rendered: the blocks its elements stand for (`HTMLDisplay`), shown flattened (`flattened`), aligned and
/// running the way the HTML says. The view doesn't take typing while it shows this: editing shows the source (`revealsSource`).
nonisolated extension BlockRenderer {
    static func htmlText(_ display: HTMLDisplay, theme: EditorTheme, images: ImageContext? = nil) -> NSAttributedString {
        let text = flattened(display.document, theme: theme, images: images) { index, style in
            style.alignment = textAlignment(display.alignments[index])
            style.baseWritingDirection = writingDirection(display.directions[index])
        }
        return NSAttributedString(attributedString: text)
    }

    private static func writingDirection(_ direction: HTMLDisplay.Direction) -> NSWritingDirection {
        switch direction {
        case .natural:
            .natural
        case .leftToRight:
            .leftToRight
        case .rightToLeft:
            .rightToLeft
        }
    }

    private static func textAlignment(_ alignment: HTMLDisplay.Alignment) -> NSTextAlignment {
        switch alignment {
        case .natural:
            .natural
        case .left:
            .left
        case .center:
            .center
        case .right:
            .right
        }
    }
}
