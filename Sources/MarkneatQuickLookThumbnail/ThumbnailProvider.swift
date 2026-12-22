import AppKit
import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import QuickLookThumbnailing

/// A Markdown file's thumbnail in Finder: the first page of the note as it prints (`DocumentThumbnail`).
/// `Resources/MarkneatQuickLookThumbnail-Info.plist` names this class.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, (any Error)?) -> Void) {
        let url = request.fileURL
        let sheet = DocumentThumbnail.size(fitting: request.maximumSize)
        // Quick Look takes no thumbnail smaller than the request's minimum either way, so a sheet narrower than that
        // sits in the middle of one that isn't.
        let size = CGSize(width: max(sheet.width, request.minimumSize.width), height: max(sheet.height, request.minimumSize.height))
        let pixelWidth = Int((sheet.width * request.scale).rounded())
        let completion = Completion(handler: handler)
        Task {
            do {
                let image = try await Self.image(of: url, pixelWidth: pixelWidth)
                // Written here, off the main actor: Quick Look calls the drawing on a thread of its own, where a
                // closure of the main actor's would trap.
                completion.handler(QLThumbnailReply(contextSize: size) { context in
                    // The context counts in pixels, not `size`'s points.
                    let scale = CGSize(width: CGFloat(context.width) / size.width, height: CGFloat(context.height) / size.height)
                    let frame = CGRect(
                        x: (size.width - sheet.width) / 2 * scale.width,
                        y: (size.height - sheet.height) / 2 * scale.height,
                        width: sheet.width * scale.width,
                        height: sheet.height * scale.height
                    )
                    context.draw(image, in: context.convertToUserSpace(frame))
                    return true
                }, nil)
            } catch {
                // A file that isn't text, or can't be read: Finder shows its icon.
                completion.handler(nil, error)
            }
        }
    }

    /// How much of a file a thumbnail reads, in bytes: several times what fills its one page, which is all it shows,
    /// so a note of any size costs the same.
    private static let sourceLimit = 32 * 1_024

    private static func image(of url: URL, pixelWidth: Int) async throws -> CGImage {
        do {
            let start = try MarkdownFileStart(of: url, limit: sourceLimit)
            return try await page(of: start.document, pixelWidth: pixelWidth)
        } catch MarkdownFileError.locked {
            guard let image = await DocumentThumbnail.lockedImage(pixelWidth: pixelWidth) else {
                throw MarkdownFileError.locked
            }
            return image
        }
    }

    /// The page's image, laid out by views, which belong to the main actor, in the app's accent (from the catalog
    /// `scripts/desktop/build.sh` gives each extension).
    @MainActor
    private static func page(of document: MarkdownDocument, pixelWidth: Int) async throws -> CGImage {
        let theme = EditorTheme(accent: NSColor(named: "AccentColor") ?? .controlAccentColor)
        guard let image = try await DocumentThumbnail.image(of: document, theme: theme, pixelWidth: pixelWidth) else {
            throw CocoaError(.fileReadUnknown)
        }
        return image
    }
}

/// Quick Look's completion handler, which it lets be called later from any thread, though its type doesn't say so.
private struct Completion: @unchecked Sendable {
    let handler: (QLThumbnailReply?, (any Error)?) -> Void
}
