import AppKit
import MarkneatKit
import Synchronization

/// Find's view of the rendered document: its display text as one string (`DocumentText`), each block's text and a line
/// break, which the find bar searches on a background queue while incremental search runs.
///
/// Only the string is read off the main thread, from a snapshot of the document the list hands over as it changes;
/// where matches are, and gathering Replace All's, go to the list (`BlockListView+Find.swift`), which the engine selects
/// and replaces through (`BlockListEngine+Find.swift`).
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
    ///
    /// Past the end (a search began over a longer document, which an edit has since replaced: its results are dropped,
    /// `noteClientStringWillChange()`), line breaks, reaching as far back as forward from `characterIndex` (but not
    /// before the end), so a search going either way gets past them in strides; a match there selects and replaces
    /// nothing, being past the end. Never an empty range: AppKit's search asks again at the same index, and again, until
    /// it throws, ending the app.
    nonisolated func string(
        at characterIndex: Int,
        effectiveRange outRange: NSRangePointer,
        endsWithSearchBoundary outFlag: UnsafeMutablePointer<ObjCBool>
    ) -> String {
        outFlag.pointee = true
        let text = text
        guard let text, let (leaf, start) = text.leaf(containing: characterIndex) else {
            let length = Self.pastTheEnd.utf16.count
            outRange.pointee = NSRange(location: min(max(characterIndex - length / 2, text?.length ?? 0), characterIndex), length: length)
            return Self.pastTheEnd
        }
        let string = text.text(ofLeaf: leaf) + "\n"
        outRange.pointee = NSRange(location: start, length: string.utf16.count)
        return string
    }

    /// What a search past the end reads, in runs this long: a search that began over 100 MB more than there is now gets
    /// past it within a few thousand asks.
    private nonisolated static let pastTheEnd = String(repeating: "\n", count: 1 << 16)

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
        list?.engine.findSelectedRange(orLastCaret: true) ?? NSRange(location: 0, length: 0)
    }

    var selectedRanges: [NSValue] {
        get {
            [NSValue(range: firstSelectedRange)]
        }
        set {
            if let range = newValue.first?.rangeValue {
                list?.engine.selectFound(range)
            }
        }
    }

    func scrollRangeToVisible(_ range: NSRange) {
        list?.engine.revealFound(range)
    }

    /// Whether any of `ranges` can be replaced: Replace All replaces those, and leaves the rest
    /// (`BlockListView.willReplaceFound(_:)`).
    func shouldReplaceCharacters(inRanges ranges: [NSValue], with strings: [String]) -> Bool {
        list?.willReplaceFound(ranges.map(\.rangeValue)) ?? false
    }

    func replaceCharacters(in range: NSRange, with string: String) {
        list?.replaceFound(range, with: string)
    }

    func didReplaceCharacters() {
        list?.endReplacingFound()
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
