// The target's one platform switch: the window, keyboard, colors, and styles the shared code reaches, under one set of names.
import MarkneatEditorCore
import SwiftUI

#if os(macOS)
package typealias PlatformWindow = NSWindow
package typealias PlatformResponder = NSResponder

extension PlatformWindow {
    /// What holds the keyboard: a text field rather than the window's field editor it holds it through, which another
    /// field (Quick Open's) takes over.
    var keyboardHolder: PlatformResponder? {
        (firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : nil } ?? firstResponder
    }

    var keyboardIsFree: Bool {
        firstResponder == nil || firstResponder === self
    }

    /// The selection of the text field holding the keyboard, which it loses as it takes the keyboard back: it selects
    /// all its text then, where the next key would replace it.
    var keyboardFieldSelection: NSRange? {
        (firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.selectedRange() : nil }
    }

    /// Main, not key: a sheet up on the window is key, and is never main.
    var isFront: Bool {
        isMainWindow
    }

    func dropKeyboard() {
        makeFirstResponder(nil)
    }

    /// Gives `view` the keyboard, if it's shown in this window, and a text field `fieldSelection` back.
    func giveKeyboard(to view: PlatformView, fieldSelection: NSRange?) -> Bool {
        guard view.window === self, !view.isHiddenOrHasHiddenAncestor, makeFirstResponder(view) else {
            return false
        }
        if let fieldSelection, let editor = (view as? NSTextField)?.currentEditor() {
            editor.selectedRange = fieldSelection.clamped(to: (editor.string as NSString).length)
        }
        return true
    }

    func bringForward() {
        makeKeyAndOrderFront(nil)
    }

    /// Calls `moved` each time the keyboard moves, for as long as the token returned is kept.
    func observeKeyboard(_ moved: @escaping @MainActor () -> Void) -> AnyObject {
        observe(\.firstResponder) { _, _ in
            Task { @MainActor in
                moved()
            }
        }
    }
}

extension View {
    func checkboxToggleStyle() -> some View {
        toggleStyle(.checkbox)
    }

    func borderlessMenuStyle() -> some View {
        menuStyle(.borderlessButton)
    }
}
#else
package typealias PlatformWindow = UIWindow
package typealias PlatformResponder = UIResponder

extension PlatformWindow {
    var keyboardHolder: PlatformResponder? {
        Self.firstResponder(in: self)
    }

    var keyboardIsFree: Bool {
        keyboardHolder == nil
    }

    var keyboardFieldSelection: NSRange? {
        guard let field = keyboardHolder as? UITextField, let range = field.selectedTextRange else {
            return nil
        }
        let start = field.offset(from: field.beginningOfDocument, to: range.start)
        return NSRange(location: start, length: field.offset(from: range.start, to: range.end))
    }

    var isFront: Bool {
        isKeyWindow
    }

    func dropKeyboard() {
        endEditing(true)
    }

    func giveKeyboard(to view: PlatformView, fieldSelection: NSRange?) -> Bool {
        guard view.window === self, !sequence(first: view, next: \.superview).contains(where: \.isHidden), view.becomeFirstResponder() else {
            return false
        }
        if let fieldSelection, let field = view as? UITextField {
            let range = fieldSelection.clamped(to: field.offset(from: field.beginningOfDocument, to: field.endOfDocument))
            if let start = field.position(from: field.beginningOfDocument, offset: range.location),
               let end = field.position(from: start, offset: range.length) {
                field.selectedTextRange = field.textRange(from: start, to: end)
            }
        }
        return true
    }

    func bringForward() {
        guard let windowScene else {
            return
        }
        UIApplication.shared.activateSceneSession(for: UISceneSessionActivationRequest(session: windowScene.session))
    }

    /// Closes the window's scene, as the Mac closes a window.
    func close() {
        guard let windowScene else {
            return
        }
        UIApplication.shared.requestSceneSessionDestruction(windowScene.session, options: nil)
    }

    /// Follows text views' and fields' editing notices: UIKit posts none for the first responder itself changing, so a
    /// view that takes the keyboard otherwise isn't followed.
    func observeKeyboard(_ moved: @escaping @MainActor () -> Void) -> AnyObject {
        KeyboardObservation(moved)
    }

    private static func firstResponder(in view: UIView) -> UIResponder? {
        view.isFirstResponder ? view : view.subviews.lazy.compactMap(firstResponder(in:)).first
    }
}

private final class KeyboardObservation {
    private var tokens: [any NSObjectProtocol] = []

    init(_ moved: @escaping @MainActor () -> Void) {
        let names: [Notification.Name] = [
            UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
            UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification
        ]
        tokens = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in
                    moved()
                }
            }
        }
    }

    isolated deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }
}

// The Mac's names for what the shared views read that UIKit names otherwise, or lacks.
extension PlatformColor {
    nonisolated static var alternateSelectedControlTextColor: UIColor { .white }
    nonisolated static var separatorColor: UIColor { .separator }
}

extension View {
    /// iOS has no checkbox.
    func checkboxToggleStyle() -> some View {
        toggleStyle(.switch)
    }

    /// A menu's label is already borderless.
    func borderlessMenuStyle() -> some View {
        self
    }
}
#endif

extension NSRange {
    func clamped(to length: Int) -> NSRange {
        let location = Swift.min(self.location, length)
        return NSRange(location: location, length: Swift.min(self.length, length - location))
    }
}
