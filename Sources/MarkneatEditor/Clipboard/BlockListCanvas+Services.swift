import AppKit
import MarkneatEditorCore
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
        guard let list, list.isEditable, var string = pboard.string(forType: .string) ?? rich else {
            return false
        }
        // A service ends its text with a line break (rich text always does) where the selected text it was sent had
        // none: put in, it would start a block after the one replaced. Where the selection ended with a break (the
        // break after a block, or a hard break, which went out as a line feed), that break stays where it is, with the
        // text put in before it, with its own or without: the next block or line is left alone, rather than joined on or
        // retyped. Only over blocks typing goes into; over code, a rendered block, or a table, and at a caret, the text goes
        // in as sent.
        let breaks = list.selectionBreaks
        if breaks.typed, !string.isEmpty {
            if string.last?.isNewline == true {
                string.removeLast()
            }
            if breaks.ending != nil {
                let range = list.accessibilitySelectedRange()
                list.selectAccessibilityRange(NSRange(location: range.location, length: range.length - 1))
            }
        }
        return list.insertOverSelection(string)
    }
}

extension BlockListView {
    /// The selected text as a service reads it, as a drag carries a block's (`TextBlockView.writeSelection(to:type:)`):
    /// an image or a footnote marker as its Markdown and a hard break as a line feed, never the characters standing in for
    /// them, in a table's cells too.
    func servicesText() -> String? {
        guard let document = engine.document, let text = accessibleText, let range = Range(accessibilitySelectedRange()), !range.isEmpty,
              var (leafIndex, start) = text.leaf(containing: range.lowerBound) else {
            return nil
        }
        var result = ""
        while start < range.upperBound, leafIndex < document.leaves.count {
            let length = engine.length(ofLeaf: leafIndex)
            let local = max(range.lowerBound - start, 0)..<min(range.upperBound - start, length)
            if !local.isEmpty {
                result += servicesText(of: local, inLeaf: leafIndex, of: document, text: text)
            }
            if range.upperBound > start + length {
                result += "\n"
            }
            start += length + 1
            leafIndex += 1
        }
        return result
    }

    /// Whether the selected text, non-empty, lies wholly in blocks typing goes into (paragraphs, headings, empty items),
    /// from the block it starts in to the one it ends at, and the line break it ends with there (the break after a
    /// block, or a hard break's U+2028; never a block selection's, which doesn't take the break after its last block,
    /// nor one ending at an empty block, which it holds whole).
    var selectionBreaks: (typed: Bool, ending: Character?) {
        guard let document = engine.document, let text = accessibleText, let range = Range(accessibilitySelectedRange()), !range.isEmpty,
              let first = text.leaf(containing: range.lowerBound)?.index else {
            return (false, nil)
        }
        let last = text.leaf(containing: range.upperBound)?.index ?? document.leaves.count - 1
        guard first <= last, (first...last).allSatisfy({ BlockListEngine.isInline(document.leaves[$0].kind) }) else {
            return (false, nil)
        }
        // Whole blocks never take the break after the last: one there is the break before an empty last block. A
        // selection ending at an empty block's start holds it whole too (its start is its end).
        let endsAtEmpty = range.upperBound == text.start(ofLeaf: last) && engine.length(ofLeaf: last) == 0
        let ending = engine.blockSelection == nil && !endsAtEmpty ? text.string(in: (range.upperBound - 1)..<range.upperBound).first : nil
        return (true, ending?.isNewline == true ? ending : nil)
    }

    private func servicesText(of local: Range<Int>, inLeaf leafIndex: Int, of document: MarkdownDocument, text: DocumentText) -> String {
        let units = text.units(ofLeaf: leafIndex)
        // A paragraph's or heading's text, or a table row's cells (`inlineParts(of:)`), when they're what the text shows:
        // a paragraph too long to show styled shows its text alone (`BlockRenderer.paragraphSegmentThreshold`). Others
        // hold no inline parts, so their content isn't read.
        let leaf = document.leaves[leafIndex]
        let inline = (BlockListEngine.isInline(leaf.kind) || BlockListEngine.holdsCells(leaf.kind)) && engine.segmented[leaf.id] == nil
        let parts = inline ? Self.inlineParts(of: document.content(at: leafIndex)) : []
        guard let last = parts.last, last.start + last.content.length == units.count else {
            return String(decoding: units[local], as: UTF16.self)
        }
        let standIns = Dictionary(parts.flatMap { start, inline in
            inline.spans.compactMap { span -> (Int, String)? in
                guard span.range.count == 1, let markdown = MarkdownSerializer.markdown(ofStandIn: span.style) else {
                    return nil
                }
                return (start + span.range.lowerBound, markdown)
            }
        }, uniquingKeysWith: { first, _ in first })
        var result = ""
        var run: [UInt16] = []
        for offset in local {
            if let standIn = standIns[offset] {
                result += String(decoding: run, as: UTF16.self) + standIn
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
