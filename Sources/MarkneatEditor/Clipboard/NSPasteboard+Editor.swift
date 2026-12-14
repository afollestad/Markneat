import AppKit
import MarkneatEditorCore

extension NSPasteboard: EditorPasteboard {
    package func string(ofType type: String) -> String? {
        string(forType: PasteboardType(type))
    }

    package func data(ofType type: String) -> Data? {
        data(forType: PasteboardType(type))
    }

    package func holds(anyOf types: [String]) -> Bool {
        availableType(from: types.map { PasteboardType($0) }) != nil
    }

    package func images() -> [ImageImport]? {
        BlockListView.images(on: self)
    }

    package var holdsImages: Bool {
        BlockListView.holdsImages(self)
    }

    package func write(_ item: PasteboardItem) {
        let written = NSPasteboardItem()
        for (type, value) in item.strings {
            written.setString(value, forType: PasteboardType(type))
        }
        for (type, value) in item.data {
            written.setData(value, forType: PasteboardType(type))
        }
        if let lazy = item.lazy {
            written.setDataProvider(RichTextProvider(copy: lazy), forTypes: RichTextCopy.types.map { PasteboardType($0) })
        }
        clearContents()
        writeObjects([written])
    }
}

private nonisolated final class RichTextProvider: NSObject, NSPasteboardItemDataProvider, Sendable {
    private let copy: RichTextCopy

    init(copy: RichTextCopy) {
        self.copy = copy
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        switch type.rawValue {
        case PasteboardWriter.htmlType:
            item.setString(copy.html, forType: type)
        case PasteboardWriter.rtfType:
            if let data = copy.rtf {
                item.setData(data, forType: type)
            }
        default:
            break
        }
    }
}
