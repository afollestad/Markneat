import AppKit
import MarkneatKit

/// What the canvas tells VoiceOver as the document changes (`BlockListCanvas+Accessibility.swift`): the selection's and
/// the value's notices, and what the text can't say, said aloud.
extension BlockListView {
    /// Runs `body`, a key command or typing that may move the selection, so the selection's notices tell VoiceOver what
    /// moved it (`selectionDidChange()`); a command run inside another keeps the outer one's. An edit that changed nothing
    /// but moved the selection (Tab to a table's next cell, Delete stepping out of a block it can't join) is told again as
    /// a jump, so VoiceOver reads where it went: it reads nothing for a notice that says edit, leaving that to the text's
    /// change, which never comes. Not for a composition (`composing`), whose marked text is in no document.
    func reportingSelectionChange<Result>(
        _ change: AccessibilityTextChange?, composing: Bool = false, _ body: () -> Result
    ) -> Result {
        guard accessibilityChange == nil else {
            return body()
        }
        accessibilityChange = change
        let leaves = engine.document?.leaves
        let notices = selectionNotices.count
        let result = body()
        accessibilityChange = nil
        if change?.kind == .edit, !composing, selectionNotices.count != notices, let leaves, engine.document?.leaves.isIdentical(to: leaves) == true {
            postSelectionNotice()
        }
        return result
    }

    /// Has VoiceOver say `message` at once.
    func announce(_ message: String) {
        lastAnnouncement = message
        NSAccessibility.post(element: canvas, notification: .announcementRequested, userInfo: [
            .announcement: message,
            .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    /// Tells VoiceOver the text changed, after an edit or a new document.
    func accessibilityValueDidChange() {
        accessibilityValueCache = nil
        accessibilityTextCache.removeAll()
        accessibilityReads = AccessibilityReads()
        NSAccessibility.post(element: canvas, notification: .valueChanged)
    }

    // MARK: - Lists

    /// Where leaf `leafIndex` sits among lists and quotes, which VoiceOver doesn't read from the text (it passes over
    /// `AXListItemPrefix`), so a key that changes only that tells it (`announceListChange(from:at:)`). `nil` past the end.
    func listPlace(ofLeaf leafIndex: Int) -> ListPlace? {
        guard let document = engine.document, leafIndex >= 0, leafIndex < document.leaves.count else {
            return nil
        }
        let frames = document.leaves[leafIndex].containers.frames
        let quotes = frames.count { $0.listItem == nil }
        guard let depth = frames.lastIndex(where: { $0.listItem != nil }), let item = frames[depth].listItem else {
            return ListPlace(item: nil, level: 0, quotes: quotes)
        }
        let level = frames.count { $0.listItem != nil }
        let starts = !(leafIndex > 0 && document.leaves[leafIndex - 1].containers.frames.contains { $0.id == item.itemID })
        let marker: String
        if let task = item.task {
            marker = task ? "Checked" : "Unchecked"
        } else if item.marker.isOrdered {
            marker = engine.displayNumber(of: item, atDepth: depth, leaf: leafIndex).map { "\($0)" } ?? "Number"
        } else {
            marker = "Bullet"
        }
        return ListPlace(item: starts ? .starting(item.itemID, marker: marker) : .inside(item.itemID), level: level, quotes: quotes)
    }

    /// Tells VoiceOver where a list key (Return, Backspace, Tab, ⇧Tab) left the caret's block, leaf `leafIndex`, when it
    /// moved it among lists and quotes, `old` being where it was: an item's marker and level, more of the item above, or
    /// out of the list or quote. The text is the same, or the key's own text change says nothing of it.
    func announceListChange(from old: ListPlace?, at leafIndex: Int) {
        guard let old, let new = listPlace(ofLeaf: leafIndex), new != old else {
            return
        }
        let message: String
        if new.item?.id == old.item?.id, new.level == old.level {
            // In the same item still (or in none): its marker changed (a task's box gone), or a quote left inside it.
            if case .starting(_, let marker) = new.item, case .starting(_, let was) = old.item, marker != was {
                message = "\(marker), level \(new.level)"
            } else if new.quotes < old.quotes {
                message = "Out of quote"
            } else {
                return
            }
        } else {
            switch new.item {
            case .starting(_, let marker):
                message = "\(marker), level \(new.level)"
            case .inside:
                message = "Part of the item above, level \(new.level)"
            case nil:
                message = "Out of list"
            }
        }
        // Once the edit's own notices are read, which VoiceOver would speak over it.
        DispatchQueue.main.async { [weak self] in
            self?.announce(message)
        }
    }
}

/// A block's place among lists and quotes (`BlockListView.listPlace(ofLeaf:)`).
struct ListPlace: Equatable {
    enum Item: Equatable {
        /// The block starts the item, which shows `marker`: "Bullet", its number, or its box.
        case starting(UInt64, marker: String)
        case inside(UInt64)

        var id: UInt64 {
            switch self {
            case .starting(let id, _), .inside(let id):
                id
            }
        }
    }

    /// The innermost item the block's in.
    let item: Item?
    /// How many items deep the block is.
    let level: Int
    let quotes: Int
}
