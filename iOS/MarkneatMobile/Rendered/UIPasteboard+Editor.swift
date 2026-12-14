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
        contains(pasteboardTypes: types)
    }

    /// An image copied with an address as its text is the address's, which pastes as the address.
    package var holdsImages: Bool {
        hasImages && !hasURLs
    }

    package func images() -> [ImageImport]? {
        guard holdsImages else {
            return nil
        }
        if let png = data(forPasteboardType: UTType.png.identifier) {
            return [.data(png, pathExtension: "png")]
        }
        if let jpeg = data(forPasteboardType: UTType.jpeg.identifier) {
            return [.data(jpeg, pathExtension: "jpg")]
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
