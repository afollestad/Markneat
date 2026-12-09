import Foundation

/// What a source-mode command does to the text: its replacements, in UTF-16 offsets of the text before it, and where the
/// selection goes after. The editor applies it as one undo step.
public struct SourceEdit: Equatable, Sendable {
    public struct Change: Equatable, Sendable {
        public let range: Range<Int>
        public let text: String

        public init(range: Range<Int>, text: String) {
            self.range = range
            self.text = text
        }
    }

    /// Ascending and disjoint.
    public let changes: [Change]
    /// In the text after the edit.
    public let selection: Range<Int>

    public init(changes: [Change], selection: Range<Int>) {
        self.changes = changes
        self.selection = selection
    }
}

/// The state the line starting at a UTF-16 offset begins in, as source mode's highlighter knows it without reading the
/// text above again.
public typealias SourceLineStates = (Int) -> MarkdownLineLexer.State

/// Builds an edit from replacements found in any order.
struct SourceEditBuilder {
    private(set) var changes: [SourceEdit.Change] = []

    mutating func replace(_ range: Range<Int>, with text: String) {
        changes.append(SourceEdit.Change(range: range, text: text))
    }

    mutating func insert(_ text: String, at location: Int) {
        replace(location..<location, with: text)
    }

    mutating func delete(_ range: Range<Int>) {
        replace(range, with: "")
    }

    /// The changes in order, those over many lines merged into one replacement of the text between the first and last,
    /// which `NSTextView` takes far faster than thousands of ranges; nil when nothing changes.
    func ordered(in text: NSString, merging: Bool = true) -> [SourceEdit.Change]? {
        let sorted = changes.filter { !$0.range.isEmpty || !$0.text.isEmpty }.sorted { lhs, rhs in
            lhs.range.lowerBound != rhs.range.lowerBound ? lhs.range.lowerBound < rhs.range.lowerBound : lhs.range.isEmpty && !rhs.range.isEmpty
        }
        guard let first = sorted.first else {
            return nil
        }
        guard merging, sorted.count > Self.mergedCount else {
            return sorted
        }
        let span = first.range.lowerBound..<sorted.reduce(first.range.upperBound) { max($0, $1.range.upperBound) }
        var merged = ""
        var location = span.lowerBound
        for change in sorted {
            if change.range.lowerBound > location {
                merged += text.substring(with: NSRange(location: location, length: change.range.lowerBound - location))
            }
            merged += change.text
            location = max(location, change.range.upperBound)
        }
        return [SourceEdit.Change(range: span, text: merged)]
    }

    /// The most changes kept apart: each is a range of its own in the text view's undo.
    static let mergedCount = 8

    /// `edit` with `selection` (in the text before it) carried through its changes: the start past text inserted where it
    /// stands (a caret before it, unless `caretForward`), the end before it.
    func edit(in text: NSString, selecting selection: Range<Int>, caretForward: Bool = true) -> SourceEdit? {
        guard let ordered = ordered(in: text, merging: false) else {
            return nil
        }
        let start = Self.map(selection.lowerBound, through: ordered, forward: !selection.isEmpty || caretForward)
        let end = selection.isEmpty ? start : max(start, Self.map(selection.upperBound, through: ordered, forward: false))
        return SourceEdit(changes: self.ordered(in: text) ?? ordered, selection: start..<end)
    }

    /// `edit` with the selection given in the text after it.
    func edit(in text: NSString, selection: Range<Int>) -> SourceEdit? {
        ordered(in: text).map { SourceEdit(changes: $0, selection: selection) }
    }

    /// Where `location`, in the text before `changes`, stands after them. Text inserted right at it goes after it when
    /// `forward`; a location inside a replaced range goes to the replacement's end, or its start when not `forward`.
    static func map(_ location: Int, through changes: [SourceEdit.Change], forward: Bool) -> Int {
        var shift = 0
        for change in changes {
            let range = change.range
            let length = change.text.utf16.count
            if location < range.lowerBound || (location == range.lowerBound && !range.isEmpty) {
                break
            }
            if location == range.lowerBound {
                // An insertion right at it.
                return location + shift + (forward ? length : 0)
            }
            if location < range.upperBound {
                return range.lowerBound + shift + (forward ? length : 0)
            }
            shift += length - range.count
        }
        return location + shift
    }
}
