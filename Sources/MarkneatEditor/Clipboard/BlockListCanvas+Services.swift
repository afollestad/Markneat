import AppKit
import MarkneatKit

/// The Services requestor for the whole document, whichever of its views has the keyboard: the selected text goes out,
/// and text that comes back goes in as typed over the selection. Writing Tools' panel replaces through it (Replace on a
/// summary or a list), not through its coordinator. A block's own text view, which reads plain text only and one block
/// at a time, would turn away the rich text it offers.
extension BlockListCanvas: NSServicesMenuRequestor {
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        let types: [NSPasteboard.PasteboardType] = [.string, .rtf]
        guard let list, sendType.map(types.contains) ?? true, returnType.map(types.contains) ?? true,
              returnType == nil || list.isEditable, sendType == nil || list.accessibilitySelectedRange().length > 0 else {
            return super.validRequestor(forSendType: sendType, returnType: returnType)
        }
        return self
    }

    func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let list, let string = list.servicesText() else {
            return false
        }
        pboard.clearContents()
        var wrote = false
        if types.contains(.string) {
            wrote = pboard.setString(string, forType: .string) || wrote
        }
        if types.contains(.rtf), let rtf = NSAttributedString(string: string).rtf(from: NSRange(location: 0, length: (string as NSString).length)) {
            wrote = pboard.setData(rtf, forType: .rtf) || wrote
        }
        return wrote
    }

    func readSelection(from pboard: NSPasteboard) -> Bool {
        let rich = pboard.data(forType: .rtf).flatMap { NSAttributedString(rtf: $0, documentAttributes: nil)?.string }
        guard let list, list.isEditable, let string = pboard.string(forType: .string) ?? rich else {
            return false
        }
        return list.insertOverSelection(string)
    }
}

extension BlockListView {
    /// The selected text as a service reads it, as a drag carries a block's (`TextBlockView.writeSelection(to:type:)`):
    /// an image as its Markdown and a hard break as a line feed, never the characters standing in for them, in a table's
    /// cells too.
    func servicesText() -> String? {
        guard let document, let text = accessibleText, let range = Range(accessibilitySelectedRange()), !range.isEmpty,
              var (leafIndex, start) = text.leaf(containing: range.lowerBound) else {
            return nil
        }
        var result = ""
        while start < range.upperBound, leafIndex < document.leaves.count {
            let length = length(ofLeaf: leafIndex)
            let local = max(range.lowerBound - start, 0)..<min(range.upperBound - start, length)
            if !local.isEmpty {
                result += Self.servicesText(of: local, inLeaf: leafIndex, of: document, text: text)
            }
            if range.upperBound > start + length {
                result += "\n"
            }
            start += length + 1
            leafIndex += 1
        }
        return result
    }

    private static func servicesText(of local: Range<Int>, inLeaf leafIndex: Int, of document: MarkdownDocument, text: DocumentText) -> String {
        let units = text.units(ofLeaf: leafIndex)
        // A paragraph's or heading's text, or a table row's cells (`inlineParts(of:)`), when they're what the text shows.
        let parts = units.count < LeafTextCache.threshold ? inlineParts(of: document.content(at: leafIndex)) : []
        guard let last = parts.last, last.start + last.content.length == units.count else {
            return String(decoding: units[local], as: UTF16.self)
        }
        let images = Dictionary(parts.flatMap { start, inline in
            inline.spans.compactMap { span -> (Int, ImageSpec)? in
                guard case .image(let spec) = span.style, span.range.count == 1 else {
                    return nil
                }
                return (start + span.range.lowerBound, spec)
            }
        }, uniquingKeysWith: { first, _ in first })
        var result = ""
        var run: [UInt16] = []
        for offset in local {
            if let image = images[offset] {
                result += String(decoding: run, as: UTF16.self) + MarkdownSerializer.markdown(of: image)
                run = []
            } else {
                run.append(units[offset] == 0x2028 ? 0x0A : units[offset])
            }
        }
        return result + String(decoding: run, as: UTF16.self)
    }
}

/// A block's Services requestor is the document's (`BlockListCanvas+Services.swift`).
extension TextBlockView {
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        list?.canvas.validRequestor(forSendType: sendType, returnType: returnType)
    }
}
