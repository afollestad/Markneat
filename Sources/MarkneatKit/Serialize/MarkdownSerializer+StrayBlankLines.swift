import Foundation

/// Blank lines an editing state needed, read back from the file once the state is over. A save writes what the model
/// holds at that moment: a blank line under a paragraph before an empty nested item (`needsBlankLineBefore`), blank lines
/// around an empty paragraph between two items, between two quotes side by side in a tight item, or between a list and
/// the paragraph above it. Re-based on that file, the next leaf keeps those lines as its separator after the item gets
/// text, the paragraph goes, the quote comes off, or the paragraph joins the list, loosening a list its frames call
/// tight.
extension Writer {
    /// Whether `leaf`'s separator, `range` of the file (not empty), holds nothing but blank lines that loosen a list the
    /// model calls tight, where `TriviaPolicy` would write none: between two of its items, or between blocks of a tight
    /// item (not inside a quote there, nor after a divider, whose blank lines cmark-gfm doesn't count). Only where the
    /// leaf or the one before it is rewritten, so a file nobody edited keeps its bytes. Mutating only so a call borrows
    /// the writer rather than copying it, and inlined, with the rest out of line, so the check every untouched leaf of a
    /// loose list makes stays small: a save asks it of most leaves.
    @inline(__always)
    mutating func separatorOnlyLoosens(_ leaf: Leaf, _ range: Range<Int>, containers: ContainerPath, shared: Int) -> Bool {
        let writtenAsRead: Bool
        if case .source = leaf.body, containers === leaf.containers {
            writtenAsRead = true
        } else {
            writtenAsRead = false
        }
        guard !writtenAsRead || rewritten.last == true else {
            return false
        }
        return separatorLoosens(leaf, range, writtenAsRead: writtenAsRead, containers: containers, shared: shared)
    }

    /// `separatorOnlyLoosens(_:_:containers:shared:)` past its first check: the leaf, or the one before it, is rewritten.
    private mutating func separatorLoosens(_ leaf: Leaf, _ range: Range<Int>, writtenAsRead: Bool, containers: ContainerPath, shared: Int) -> Bool {
        // After a block that writes nothing yet (an empty paragraph), the lines stay for when it gets text.
        guard let previous, previous.kind != .thematicBreak,
              blankLeaves.last != leaves.count - 1, Self.loosensAList(between: previous.containers, and: containers, shared: shared) else {
            return false
        }
        let before = TriviaPolicy.Previous(leaf: previous, containers: previous.containers, runsToBlankLine: previousRunsToBlankLine)
        guard !TriviaPolicy.needsBlankLine(after: before, before: leaf, containers: containers),
              let quoteMarkers = Self.mostQuoteMarkers(onBlankLines: document.source.bytes[range]) else {
            return false
        }
        // A `>` past the quotes the two leaves share is a quote's own blank line, opening or closing it there, which
        // cmark-gfm doesn't count, and which keeps that quote apart from what follows it (`> q`, `>`, then text). Before
        // a leaf written as it was it stays; a rewritten leaf gets the separator it needs afresh.
        if writtenAsRead, quoteMarkers > containers.frames.prefix(shared).count(where: { $0.listItem == nil }) {
            return false
        }
        // Written as it was, the leaf gets none of the blank line its first line may need under a paragraph still open
        // (an empty item's marker, an ordered item past 1, a `---` divider, which a rewritten one is respelled out of),
        // which a rewritten one gets after its separator: it keeps one wherever an item opening there could need it, as
        // if empty (only an empty one reaches here with a stray line), and before any divider.
        return !writtenAsRead || (leaf.kind != .thematicBreak && !needsBlankLineBefore(blank: true, containers: containers, opening: shared))
    }

    /// The most `>` markers on one line of `bytes`, or `nil` when a line holds anything but them, spaces and tabs (a
    /// list marker opening an item on a line of its own, or text).
    private static func mostQuoteMarkers(onBlankLines bytes: ArraySlice<UInt8>) -> Int? {
        var most = 0
        var onLine = 0
        for byte in bytes {
            switch byte {
            case 32, 9, 13:
                continue
            case 10:
                onLine = 0
            case UInt8(ascii: ">"):
                onLine += 1
                most = max(most, onLine)
            default:
                return nil
            }
        }
        return most
    }

    /// Whether a blank line between a leaf in `previous` and one in `next` (sharing `shared` frames) is one cmark-gfm
    /// counts against a list's tightness: it parts two items of a list, or sits in an item rather than in a quote
    /// inside it.
    private static func loosensAList(between previous: ContainerPath, and next: ContainerPath, shared: Int) -> Bool {
        if shared < previous.depth, shared < next.depth, previous.frames[shared].listItem != nil, next.frames[shared].listItem != nil {
            return true
        }
        guard shared > 0, next.frames[shared - 1].listItem != nil else {
            return false
        }
        return true
    }
}
