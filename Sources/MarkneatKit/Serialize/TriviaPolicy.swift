import Foundation

/// The separator a new or moved leaf gets from the leaf before it (`LeafText.automatic`).
enum TriviaPolicy {
    /// The leaf before, as it was written.
    struct Previous {
        var leaf: Leaf
        var containers: ContainerPath
        /// For an HTML block, whether it continues until a blank line (rather than stopping at an end marker like `-->`).
        var runsToBlankLine: Bool
    }

    /// The bytes between `previous`'s last line and `next`'s first: nothing, or a blank line carrying the quote markers
    /// of the containers both share.
    static func separator(after previous: Previous?, before next: Leaf, containers: ContainerPath, lineEnding: [UInt8]) -> [UInt8] {
        guard let previous, needsBlankLine(after: previous, before: next, containers: containers) else {
            return []
        }
        return ContainerPrefixes.blankLine(containers, depth: ContainerPrefixes.sharedDepth(previous.containers, containers)) + lineEnding
    }

    /// Whether `separator(after:before:containers:lineEnding:)` writes a blank line, without making it.
    static func needsBlankLine(after previous: Previous, before next: Leaf, containers: ContainerPath) -> Bool {
        needsBlankLine(after: previous.leaf, previous.containers, previous.runsToBlankLine, before: next, containers)
    }

    private static func needsBlankLine(
        after previous: Leaf,
        _ previousContainers: ContainerPath,
        _ previousRunsToBlankLine: Bool,
        before next: Leaf,
        _ containers: ContainerPath
    ) -> Bool {
        if case .tableRow(let lhs) = previous.kind, case .tableRow(let rhs) = next.kind, lhs.table === rhs.table {
            return false
        }
        let shared = ContainerPrefixes.sharedDepth(previousContainers, containers)
        if shared < containers.depth, shared < previousContainers.depth {
            switch (previousContainers.frames[shared], containers.frames[shared]) {
            case (.listItem(let closing), .listItem(let opening)):
                // Two items of one list sit on consecutive lines when the list is tight.
                return closing.listID != opening.listID || !opening.isTight
            case (.quote, .quote):
                // A quote's `>` right under another's would continue it, so a blank line parts them even in a tight
                // item, though it loosens that item's list: no Markdown keeps both the quotes apart and the list tight.
                return true
            default:
                break
            }
        }
        // Inside a tight item, a blank line would loosen the whole list, so it goes in only where the block would
        // otherwise continue the one before.
        let sharedItem = containers.frames.prefix(shared).last { frame in
            if case .listItem = frame {
                return true
            }
            return false
        }
        if case .listItem(let item) = sharedItem, item.isTight {
            return continues(
                previous,
                runningToBlankLine: previousRunsToBlankLine,
                into: next,
                opensContainer: shared < containers.depth,
                closesContainer: shared < previousContainers.depth
            )
        }
        // Elsewhere, blocks get a blank line between them; `---` needs one, or it underlines the text above.
        return true
    }

    /// Whether `next`, written right after `previous`, would read as more of it: text after a paragraph, a footnote, or a
    /// table (whose rows run on to the next blank line, taking any row), anything after an HTML block that runs to a
    /// blank line, or indented code after indented code. A table's rows start a table after a paragraph of their own
    /// container, but are more of one in a container that closes there (`closesContainer`), whose lines they continue.
    private static func continues(
        _ previous: Leaf,
        runningToBlankLine: Bool,
        into next: Leaf,
        opensContainer: Bool,
        closesContainer: Bool
    ) -> Bool {
        if case .tableRow = previous.kind, case .tableRow = next.kind {
            // Rows of the same table were handled before; another table's would join this one.
            return true
        }
        switch previous.kind {
        case .htmlBlock:
            return runningToBlankLine
        case .paragraph, .heading(_, .setext), .raw, .tableRow:
            guard !opensContainer else {
                return false
            }
            switch next.kind {
            case .paragraph, .heading(_, .setext), .code(.indented), .htmlBlock, .raw, .empty:
                return true
            case .tableRow:
                return closesContainer
            default:
                return false
            }
        case .code(.indented):
            return next.kind == .code(.indented)
        default:
            return false
        }
    }
}
