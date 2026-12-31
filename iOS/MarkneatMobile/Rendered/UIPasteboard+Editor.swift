import MarkneatEditorCore
import UIKit
import UniformTypeIdentifiers

extension UIPasteboard: EditorPasteboard {
    package func string(ofType type: String) -> String? {
        (value(forPasteboardType: type) as? String) ?? data(forPasteboardType: type).flatMap { String(data: $0, encoding: .utf8) }
    }

    package func data(ofType type: String) -> Data? {
        data(forPasteboardType: type)
    }

    package func holds(anyOf types: [String]) -> Bool {
        contains(pasteboardTypes: types) || types.contains(PasteboardWriter.plainTextType) && holdsLink
    }

    /// Whether the first item, the one text is read from, is a link: a share sheet's Copy Link puts it here with no text type
    /// beside it, and UIKit reads it as text anyway. A file's address means nothing in a note. Not `hasURLs`, which counts
    /// every item.
    private var holdsLink: Bool {
        contains(pasteboardTypes: [UTType.url.identifier]) && !contains(pasteboardTypes: [UTType.fileURL.identifier])
    }

    /// The image types kept as they are, the first found taken.
    private static let imageTypes: [(type: UTType, pathExtension: String)] = [
        (.png, "png"), (.jpeg, "jpg"), (.heic, "heic"), (.heif, "heif"), (.webP, "webp")
    ]

    /// An image beside its web address, as a browser's Copy leaves them, is what was copied. Not `hasImages`, which leaves
    /// out HEIC and WebP, and counts items past the first, the only one `images()` reads.
    package var holdsImages: Bool {
        contains(pasteboardTypes: (Self.imageTypes.map(\.type) + [.gif, .tiff]).map(\.identifier))
    }

    package func images() -> [ImageImport]? {
        guard holdsImages else {
            return nil
        }
        for (type, pathExtension) in Self.imageTypes {
            if let data = data(forPasteboardType: type.identifier) {
                return [.data(data, pathExtension: pathExtension)]
            }
        }
        return image?.pngData().map { [.data($0, pathExtension: "png")] }
    }

    package func write(_ item: PasteboardItem) {
        let provider = NSItemProvider()
        for (type, value) in item.strings {
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                completion(Data(value.utf8), nil)
                return nil
            }
        }
        for (type, value) in item.data {
            provider.registerDataRepresentation(forTypeIdentifier: type, visibility: .all) { completion in
                completion(value, nil)
                return nil
            }
        }
        if let copy = item.lazy {
            // Made only when an app asks for them.
            provider.registerDataRepresentation(forTypeIdentifier: PasteboardWriter.htmlType, visibility: .all) { completion in
                completion(Data(copy.html.utf8), nil)
                return nil
            }
            provider.registerDataRepresentation(forTypeIdentifier: PasteboardWriter.rtfType, visibility: .all) { completion in
                completion(copy.rtf, nil)
                return nil
            }
        }
        itemProviders = [provider]
    }
}
