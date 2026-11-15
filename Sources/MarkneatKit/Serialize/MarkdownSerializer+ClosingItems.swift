import Foundation

/// Where a list item closing above a leaf ends, as cmark-gfm reads it: the content column a line indented that far
/// would continue it at, for the leaf's indent and an empty item's marker.
extension Writer {
    /// `lines`, for a leaf in `containers` that opens no item, without a kept first-line prefix whose indent reaches the
    /// text of the outermost item closing right above (`previousText`'s): written there, the leaf would read as more of
    /// that item. A smaller indent stays, as it read.
    func droppingContinuingIndent(_ lines: inout [Line], containers: ContainerPath) {
        guard let prefix = lines.first?.prefix else {
            return
        }
        if reachesClosingItem(prefix[...], containers: containers) {
            lines[0].prefix = nil
        }
    }

    /// Whether a leaf in `containers` whose body `range` is written as it was would read as more of the item closing
    /// above: its first line's indent reaches the item's text. The first line alone, which is all that places it,
    /// however long the block.
    func continuesClosingItem(_ range: Range<Int>, containers: ContainerPath) -> Bool {
        let lineStart = document.source.lineRange(document.source.line(containing: range.lowerBound)).lowerBound
        return reachesClosingItem(document.source.bytes[lineStart..<range.upperBound], containers: containers)
    }

    /// Whether an empty item's marker, moved right (`ContainerPrefixes.firstLine(blank:)`) to the columns in `prefix`,
    /// stays short of the content column of the item closing above: there it would read as more of that item (a
    /// setext underline under its text, or a nested item).
    func blankMarkerFits(_ prefix: [UInt8], containers: ContainerPath) -> Bool {
        guard case .listItem(let item)? = containers.frames.last, let closing = closingItem(above: containers) else {
            return true
        }
        return ContainerPrefixes.columns(prefix) - ContainerPrefixes.width(of: item.marker) < closing.column
    }

    /// Whether `line`, a leaf's first in `containers`, is indented past the containers it shares with the item closing
    /// above as far as that item's text, where it would read as more of it.
    private func reachesClosingItem(_ line: ArraySlice<UInt8>, containers: ContainerPath) -> Bool {
        guard let closing = closingItem(above: containers) else {
            return false
        }
        var meter = LinePrefixMeter(line)
        return meter.strip(closing.shared) && meter.take(.max) >= closing.indent
    }

    /// The outermost item that closes between `previousText` and a leaf in `containers`: its content column, the
    /// containers the two share (all it's in), and its own indent past those, which a line continues it at. `nil` when
    /// no item closes, or a quote closes first and takes the items inside it along: no line without its `>` continues
    /// them.
    private func closingItem(above containers: ContainerPath) -> ClosingItem? {
        guard let previousText else {
            return nil
        }
        let frames = previousText.containers.frames
        let shared = ContainerPrefixes.sharedDepth(previousText.containers, containers)
        guard let item = frames.indices.dropFirst(shared).first(where: { Self.isItem(frames[$0]) }),
              !frames[shared..<item].contains(where: { !Self.isItem($0) }) else {
            return nil
        }
        let column = ContainerPrefixes.columns(ContainerPrefixes.continuation(ContainerPath(Array(frames.prefix(item + 1)))))
        return ClosingItem(column: column, shared: frames[..<shared], indent: frames[item].listItem?.contentIndent ?? 0)
    }
}

/// The outermost list item closing above a leaf (`Writer.closingItem(above:)`).
private struct ClosingItem {
    /// Its content column, as continuation lines are written.
    let column: Int
    /// The containers it shares with the leaf.
    let shared: ArraySlice<ContainerFrame>
    /// The indent past `shared` a line continues it at.
    let indent: Int
}
