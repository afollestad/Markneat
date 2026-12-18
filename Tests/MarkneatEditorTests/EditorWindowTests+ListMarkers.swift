import AppKit
import MarkneatTestSupport
import Testing

@testable import MarkneatEditor
@testable import MarkneatEditorCore
@testable import MarkneatKit

/// Where a list item's marker or task box sits beside its first line.
extension EditorWindowTests {
    /// The canvas baseline of the first `text` in leaf `leaf`'s first block.
    private static func baseline(of text: String, inLeaf leaf: Int, _ editing: Editing) throws -> CGFloat {
        let engine = editing.list.engine
        let view = try #require(engine.mounted[engine.index.firstItem(ofLeaf: leaf)]?.view)
        let layoutManager = try #require(view.blockLayoutManager)
        let location = (view.string as NSString).range(of: text).location
        try #require(location != NSNotFound)
        let glyph = layoutManager.glyphIndexForCharacter(at: location)
        let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let line = view.textOrigin.y + fragment.minY + layoutManager.location(forGlyphAt: glyph).y
        return view.canvasRect(fromView: CGRect(x: 0, y: line, width: 0, height: 0)).minY
    }

    /// The baseline the first marker or task box in the canvas's chrome stands on.
    private static func markerBaseline(_ editing: Editing) -> CGFloat {
        let theme = editing.list.engine.theme
        for chrome in editing.list.canvas.chrome {
            switch chrome {
            case .marker(_, _, let baseline):
                return baseline
            case .checkbox(let box, _, _, _):
                return box.midY + theme.bodyFont.xHeight / 2
            default:
                continue
            }
        }
        Issue.record("No marker in the chrome")
        return 0
    }

    private static func editing(_ markdown: String, textSize: CGFloat, folder: TemporaryFolder) -> Editing {
        let editing = Editing(markdown)
        editing.list.setTheme(EditorTheme(textSize: textSize, accent: accent))
        editing.list.engine.setImageSource(directory: folder.url, allowsRemote: false)
        editing.window.layoutIfNeeded()
        editing.list.tile()
        return editing
    }

    @Test(arguments: [
        ("- ![build](https://example.com/badge.png) passing\n", 14),
        ("- ![build](https://example.com/badge.png) passing\n", 28),
        ("- [ ] ![build](https://example.com/badge.png) passing\n", 14),
        ("- [^1] passing\n\n[^1]: The note.\n", 14),
        ("- [^1] passing\n\n[^1]: The note.\n", 28)
    ] as [(String, CGFloat)])
    func aListMarkerSitsOnItsFirstTextsBaseline(markdown: String, textSize: CGFloat) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let editing = Self.editing(markdown, textSize: textSize, folder: folder)
        defer { editing.close() }
        #expect(abs(try Self.markerBaseline(editing) - Self.baseline(of: "passing", inLeaf: 0, editing)) <= 0.5)
    }

    /// Against the same item with text after it, whose line the placeholder sets alike.
    @Test(arguments: [14, 28] as [CGFloat])
    func anItemOfOnlyAnUnloadedImageKeepsItsMarkerOnTheBaseline(textSize: CGFloat) throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let image = Self.editing("- ![build](https://example.com/badge.png)\n", textSize: textSize, folder: folder)
        defer { image.close() }
        let texted = Self.editing("- ![build](https://example.com/badge.png) passing\n", textSize: textSize, folder: folder)
        defer { texted.close() }
        #expect(abs(try Self.markerBaseline(image) - Self.baseline(of: "passing", inLeaf: 0, texted)) <= 0.5)
    }
}
