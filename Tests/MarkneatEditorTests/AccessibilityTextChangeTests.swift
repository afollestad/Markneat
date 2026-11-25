import AppKit
import Testing

@testable import MarkneatEditor

/// The key commands' moves as VoiceOver reads them from a text view's selection notices, under the keys and values
/// WebKit and AppKit send.
@Suite
struct AccessibilityTextChangeTests {
    @Test
    func commandsNameWhatTheyMove() {
        #expect(AccessibilityTextChange(command: #selector(NSResponder.moveUp(_:))) == .init(kind: .move, direction: .previous, granularity: .line))
        #expect(AccessibilityTextChange(command: #selector(NSResponder.moveToEndOfDocumentAndModifySelection(_:)))
            == .init(kind: .extend, direction: .end, granularity: .document))
        #expect(AccessibilityTextChange(command: #selector(NSResponder.selectAll(_:))) == .init(kind: .extend, granularity: .all))
        #expect(AccessibilityTextChange(command: #selector(NSResponder.deleteWordBackward(_:))) == .edit)
        #expect(AccessibilityTextChange(command: #selector(NSResponder.cancelOperation(_:))) == nil)
    }

    @Test
    func noticesCarryWebKitsValues() {
        let info = AccessibilityTextChange(kind: .move, direction: .next, granularity: .line).userInfo
        #expect(info[NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextStateChangeType")] as? Int == 2)
        #expect(info[NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextSelectionDirection")] as? Int == 4)
        #expect(info[NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextSelectionGranularity")] as? Int == 3)
        #expect(AccessibilityTextChange.jump.userInfo[NSAccessibility.NotificationUserInfoKey(rawValue: "AXTextSelectionDirection")] as? Int == 5)
    }
}
