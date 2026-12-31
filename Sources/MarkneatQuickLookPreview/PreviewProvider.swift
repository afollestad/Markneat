import MarkneatKit
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
import QuickLookUI
#else
import QuickLook
import UIKit
#endif

/// Quick Look's preview of a Markdown file: the note as an exported page shows it (`PreviewPage`), which Quick Look
/// renders itself, so the extension hosts no view. `Resources/MarkneatQuickLookPreview-Info.plist` names this class
/// for both apps' extensions: the iOS one builds this file in `iOS/project.yml`.
///
/// For a file Quick Look downloads itself (only in iCloud, and swiped to or opened from Files' menu), iOS never asks a
/// data-based extension, and the spinner stays. A view controller would show the file, but can't open links or print.
final class PreviewProvider: QLPreviewProvider, QLPreviewingController {
    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let url = request.fileURL
        let look = ExportStyle.Look(AppSettings(), accent: Self.accent)
        let reply = QLPreviewReply(dataOfContentType: .html, contentSize: Self.contentSize) { reply in
            let page = try PreviewPage.load(url, look: look)
            reply.stringEncoding = .utf8
            reply.attachments = Self.attachments(of: page)
            return Data(page.html.utf8)
        }
        return reply
    }

    /// The size Quick Look opens the preview at when it has no size of its own to give: the reading column and its
    /// margins, at a page's proportions.
    private static let contentSize = CGSize(width: 860, height: 1_100)

    /// The app's accent as it resolves in the light and dark appearances, from the catalog `scripts/desktop/build.sh` and
    /// `iOS/project.yml` give each extension; the style sheet's own red if that fails. Resolved here as
    /// `ExportStyle.Accent.init(_:)` resolves a theme's accent, in `MarkneatEditorCore`, which this target doesn't link.
    private static let accent: ExportStyle.Accent = {
        #if canImport(AppKit)
        let color = NSColor(named: "AccentColor")
        #else
        let color = UIColor(named: "AccentColor")
        #endif
        guard let color, let light = hex(color, dark: false), let dark = hex(color, dark: true) else {
            return .fallback
        }
        return ExportStyle.Accent(light: light, dark: dark)
    }()

    #if canImport(AppKit)
    /// `color` in the light or dark appearance, as `#rrggbb`.
    private static func hex(_ color: NSColor, dark: Bool) -> String? {
        var resolved: NSColor?
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB)
        }
        guard let resolved else {
            return nil
        }
        return ExportStyle.Accent.hex(red: resolved.redComponent, green: resolved.greenComponent, blue: resolved.blueComponent)
    }
    #else
    /// `color` in the light or dark appearance, as `#rrggbb`.
    private static func hex(_ color: UIColor, dark: Bool) -> String? {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        guard resolved.getRed(&red, green: &green, blue: &blue, alpha: nil) else {
            return nil
        }
        return ExportStyle.Accent.hex(red: red, green: green, blue: blue)
    }
    #endif

    /// `page`'s images as Quick Look takes them, by the identifier the page's `cid:` addresses name. One that can't be
    /// read is left out, and shows as its alternative text.
    private static func attachments(of page: PreviewPage) -> [String: QLPreviewReplyAttachment] {
        var attachments: [String: QLPreviewReplyAttachment] = [:]
        for attachment in page.attachments {
            guard let data = try? Data(contentsOf: attachment.file, options: .mappedIfSafe) else {
                continue
            }
            let type = UTType(filenameExtension: attachment.file.pathExtension) ?? .image
            attachments[attachment.identifier] = QLPreviewReplyAttachment(data: data, contentType: type)
        }
        return attachments
    }
}
