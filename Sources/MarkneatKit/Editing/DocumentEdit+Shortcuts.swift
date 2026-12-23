import Foundation

/// A block's Markdown typed at the start of a paragraph, which turns the paragraph into that block as the space after it
/// is typed: `#` to `######`, `>`, `-`, `*`, `+`, `1.` or `1)`, and a task box (`[ ]` or `[x]`, after a bullet or alone).
public enum BlockShortcut: Equatable, Sendable {
    case heading(level: Int)
    case quote
    case bullet(UInt8)
    case ordered(number: Int, delimiter: UInt8)
    /// A task item: a new one with `bullet`, or with no bullet, a box for the item the paragraph opens (or a new `-`
    /// item, when it opens none).
    case task(bullet: UInt8?, checked: Bool)

    /// The length of the longest shortcut, its space included: a list number of the nine digits Markdown allows. Text
    /// longer than this needn't be read for one.
    public static let longestLength = 11

    /// The shortcut `text` spells, whole: what precedes the caret, ending in the space just typed.
    public static func matching(_ text: String) -> BlockShortcut? {
        let units = Array(text.utf8)
        guard units.count >= 2, units.last == UInt8(ascii: " ") else {
            return nil
        }
        let body = Array(units.dropLast())
        if body.allSatisfy({ $0 == UInt8(ascii: "#") }), body.count <= 6 {
            return .heading(level: body.count)
        }
        if body == [UInt8(ascii: ">")] {
            return .quote
        }
        if body.count == 1, Self.bullets.contains(body[0]) {
            return .bullet(body[0])
        }
        if let box = Self.taskBox(body.suffix(3)) {
            if body.count == 3 {
                return .task(bullet: nil, checked: box)
            }
            if body.count == 5, Self.bullets.contains(body[0]), body[1] == UInt8(ascii: " ") {
                return .task(bullet: body[0], checked: box)
            }
        }
        if let delimiter = body.last, delimiter == UInt8(ascii: ".") || delimiter == UInt8(ascii: ")"), (2..<longestLength).contains(body.count),
           body.dropLast().allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }),
           let number = String(bytes: body.dropLast(), encoding: .utf8).flatMap({ Int($0) }) {
            return .ordered(number: number, delimiter: delimiter)
        }
        return nil
    }

    private static let bullets: Set<UInt8> = [UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+")]

    /// Whether `bytes` are a task box, and checked: `[ ]`, `[x]`, or `[X]`.
    private static func taskBox(_ bytes: ArraySlice<UInt8>) -> Bool? {
        let box = Array(bytes)
        guard box.count == 3, box[0] == UInt8(ascii: "["), box[2] == UInt8(ascii: "]") else {
            return nil
        }
        switch box[1] {
        case UInt8(ascii: " "):
            return false
        case UInt8(ascii: "x"), UInt8(ascii: "X"):
            return true
        default:
            return nil
        }
    }
}

extension MarkdownDocument {
    /// Whether the leaf at `index` turns into the block `shortcut` names: a paragraph whose first `length` characters
    /// are the shortcut, unstyled but for bold, italic, strikethrough or underline going on past it (typed at the start
    /// of `**Note:**`, the marker takes the run's style). A paragraph that starts a list item takes only a task box: a
    /// list there would be the item's first block, which reads as a nested list. A task box takes no paragraph in a quote.
    public func canApply(_ shortcut: BlockShortcut, length: Int, at index: Int) -> Bool {
        guard leaves[index].kind == .paragraph, case .inline(let content) = content(at: index), content.length >= length else {
            return false
        }
        guard content.spans.allSatisfy({ $0.range.lowerBound >= length || $0.style.isEmphasisLike && $0.range.upperBound > length }) else {
            return false
        }
        // cmark-gfm finds a task box only on a line that starts with its item's marker, never after a quote's `>`.
        let inQuote = leaves[index].containers.frames.contains { $0.listItem == nil }
        switch shortcut {
        case .heading, .quote:
            return true
        case .task where inQuote:
            return false
        case .task(bullet: nil, _):
            return itemOpened(at: index).map { $0.task == nil } ?? true
        case .bullet, .ordered, .task:
            return itemOpened(at: index) == nil
        }
    }

    /// Turns the leaf at `index` into the block `shortcut` names, dropping its first `length` characters (the
    /// shortcut). A new list item joins a list it follows or precedes when Markdown would read it as one of its items.
    public mutating func apply(_ shortcut: BlockShortcut, length: Int, at index: Int) {
        guard canApply(shortcut, length: length, at: index) else {
            return
        }
        let rest = content(at: index).slice(length..<content(at: index).length)
        replaceContent(at: index, with: rest)
        switch shortcut {
        case .heading(let level):
            // Its soft breaks spaces, as they show, as for Format ▸ Heading (`makeHeading(at:level:)`).
            replaceContent(at: index, with: .inline(content(at: index).asInline.onOneLine))
            changeKind(at: index, to: .heading(level: level, style: .atx(closed: false)))
        case .quote:
            setContainers(at: index, leaves[index].containers.appending(.quote(id: makeIdentifier())))
            // A quote right after it, written tight (`b\n> q`), would read as more of this one: as Format ▸ Quote does
            // (`rewriteContainers`), the block after gets the separator `TriviaPolicy` picks, a blank line between quotes.
            predecessorChanged(at: index + 1)
        case .bullet(let bullet):
            makeItem(at: index, marker: .bullet(bullet), task: nil)
        case let .ordered(number, delimiter):
            makeItem(at: index, marker: .ordered(start: number, number: number, delimiter: delimiter), task: nil)
        case let .task(bullet, checked):
            if bullet == nil, itemOpened(at: index) != nil {
                setTask(checked, ofItemAt: leaves[index].containers.depth - 1, around: index)
            } else {
                makeItem(at: index, marker: .bullet(bullet ?? UInt8(ascii: "-")), task: checked)
            }
        }
        // A container's block with no text left is the container's empty block.
        if rest.length == 0, leaves[index].kind == .paragraph, opensInnermostContainer(at: index) {
            setKind(at: index, .empty)
            replaceContent(at: index, with: .none)
        }
        // A heading, or a quote, writes something even empty: between two items of a list, it cuts the list.
        settleLists(around: index)
    }

    /// Puts the leaf at `index` in a new list item with `marker`: the next item of a list it follows (or the first of
    /// one after it) that reads as one with it, or a list of its own.
    mutating func makeItem(at index: Int, marker: ListMarker, task: Bool?) {
        let containers = leaves[index].containers
        let item: ListItemFrame
        if let before = itemBeside(index, step: -1), before.marker.readsAsSameList(as: marker) {
            item = before.nextSibling(itemID: makeIdentifier(), task: task)
        } else if let after = itemBeside(index, step: 1), after.marker.readsAsSameList(as: marker) {
            item = after.joining(itemID: makeIdentifier(), task: task)
        } else {
            item = ListItemFrame(
                itemID: makeIdentifier(),
                listID: makeIdentifier(),
                marker: marker,
                task: task,
                contentIndent: ContainerPrefixes.width(of: marker) + 1,
                isTight: true
            )
        }
        setContainers(at: index, containers.appending(.listItem(item)))
        // A table written tight under the item would read as lazy lines of its text.
        predecessorChanged(at: index + 1)
        if item.marker.isOrdered {
            restructuredLists.insert(item.listID)
        }
        joinAdjacentLists(at: index + 1)
    }

    /// The item of a list a new item at `index` would be in, in the leaf's own containers, before it (`step` -1) or
    /// after it (1), past blocks that write nothing (more Returns), which don't part lists.
    func itemBeside(_ index: Int, step: Int) -> ListItemFrame? {
        let containers = leaves[index].containers
        let depth = containers.depth
        guard let leaf = visibleLeaf(from: index + step, step: step), leaves[leaf].containers.depth > depth,
              ContainerPrefixes.sharedDepth(leaves[leaf].containers, containers) == depth else {
            return nil
        }
        return leaves[leaf].containers.frames[depth].listItem
    }
}

extension ListItemFrame {
    /// A new item of this one's list, right before it: its marker kind and indent, with its list's start.
    func joining(itemID: UInt64, task: Bool?) -> ListItemFrame {
        ListItemFrame(itemID: itemID, listID: listID, marker: marker, task: task, contentIndent: contentIndent, isTight: isTight)
    }
}
