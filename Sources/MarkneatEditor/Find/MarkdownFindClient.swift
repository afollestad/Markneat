import AppKit
import MarkneatKit
import Synchronization

/// Find's view of the rendered document: its display text as one string (`DocumentText`), each block's text and a line
/// break, which the find bar searches on a background queue while incremental search runs.
///
/// Only the string is read off the main thread, from a snapshot of the document the list hands over as it changes;
/// where matches are, selecting one, and replacing go to the list (`BlockListView+Find.swift`).
final class MarkdownFindClient: NSObject, NSTextFinderClient {
    weak var list: BlockListView?
    private let snapshot = Mutex<DocumentText?>(nil)

    /// The document find searches, set as the list's changes (after `noteClientStringWillChange()`).
    var document: MarkdownDocument? {
        get {
            snapshot.withLock { $0?.document }
        }
        set {
            let text = newValue.map { DocumentText($0) }
            snapshot.withLock { $0 = text }
        }
    }

    private nonisolated var text: DocumentText? {
        snapshot.withLock { $0 }
    }

    nonisolated func stringLength() -> Int {
        text?.length ?? 0
    }

    /// The block holding `characterIndex`, with the break after it: no match runs on into the next block.
    nonisolated func string(
        at characterIndex: Int,
        effectiveRange outRange: NSRangePointer,
        endsWithSearchBoundary outFlag: UnsafeMutablePointer<ObjCBool>
    ) -> String {
        outFlag.pointee = true
        guard let text, let (leaf, start) = text.leaf(containing: characterIndex) else {
            outRange.pointee = NSRange(location: characterIndex, length: 0)
            return ""
        }
        let string = text.text(ofLeaf: leaf) + "\n"
        outRange.pointee = NSRange(location: start, length: string.utf16.count)
        return string
    }

    var isSelectable: Bool {
        true
    }

    var allowsMultipleSelection: Bool {
        false
    }

    var isEditable: Bool {
        list?.isEditable ?? false
    }

    var firstSelectedRange: NSRange {
        list?.findSelectedRange() ?? NSRange(location: 0, length: 0)
    }

    var selectedRanges: [NSValue] {
        get {
            [NSValue(range: firstSelectedRange)]
        }
        set {
            if let range = newValue.first?.rangeValue {
                list?.selectFound(range)
            }
        }
    }

    func scrollRangeToVisible(_ range: NSRange) {
        list?.revealFound(range)
    }

    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool {
        guard let list else {
            return false
        }
        return ranges.allSatisfy { list.canReplace($0.rangeValue) }
    }

    func replaceCharacters(in range: NSRange, with string: String) {
        list?.replaceFound(range, with: string)
    }

    func contentView(at index: Int, effectiveCharacterRange outRange: NSRangePointer) -> NSView {
        guard let list else {
            outRange.pointee = NSRange(location: 0, length: stringLength())
            return NSView()
        }
        let (view, range) = list.findContentView(at: index)
        outRange.pointee = range
        return view
    }

    func rects(forCharacterRange range: NSRange) -> [NSValue]? {
        list?.findRects(for: range)
    }

    var visibleCharacterRanges: [NSValue] {
        list?.visibleFindRanges() ?? []
    }

    func drawCharacters(in range: NSRange, forContentView view: NSView) {
        list?.drawFound(range, in: view)
    }
}
