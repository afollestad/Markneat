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
    package func announce(_ message: String) {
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
}
