import MarkneatEditorCore
import MarkneatKit
import MarkneatTestSupport
import Testing
import UIKit

@testable import MarkneatMobile

/// A source command's edit, which depends on where the keyboard is (`SourceTextView.replace(_:named:)`).
extension SnapshotTests {
    /// As an image or a sketch goes in: UIKit's own replacing makes its quotes curly here, `smartQuotesType` or not.
    @Test(arguments: [false, true])
    func commandWritesItsTextAsIsWithoutTheKeyboard(inUseInAnotherWindow: Bool) async throws {
        let (view, controller) = Self.sourceView()
        let window = try showInKeyWindow(view)
        defer { window.isHidden = true }
        controller.load("One two")
        #expect(view.becomeFirstResponder())
        let field = UITextField(frame: CGRect(x: 0, y: 0, width: 200, height: 40))
        let other = inUseInAnotherWindow ? try showInKeyWindow(field) : nil
        defer { other?.isHidden = true }
        if inUseInAnotherWindow {
            #expect(field.becomeFirstResponder())
        } else {
            #expect(view.resignFirstResponder())
        }
        defer {
            _ = field.resignFirstResponder()
            _ = view.resignFirstResponder()
        }
        view.selectSource(NSRange(location: 4, length: 3))
        let text = #"<img src="a--b.png" alt="Bob's">"#

        let end = 4 + text.utf16.count
        // What has an open find bar search again: UIKit posts it only for its own edits.
        await confirmation { posted in
            let observer = NotificationCenter.default.addObserver(
                forName: UITextView.textDidChangeNotification, object: view, queue: nil
            ) { _ in posted() }
            view.apply(SourceEdit(changes: [SourceEdit.Change(range: 4..<7, text: text)], selection: end..<end), named: "Insert Sketch")
            NotificationCenter.default.removeObserver(observer)
        }
        #expect(view.string == "One \(text)")
        try await waitUntil { view.undoManager?.groupingLevel == 0 }
        view.undoManager?.undo()
        #expect(view.string == "One two")
        #expect(view.sourceSelection == NSRange(location: 4, length: 3))
        view.selectSource(NSRange(location: 0, length: 0))
        view.undoManager?.redo()
        #expect(view.string == "One \(text)")
        #expect(view.sourceSelection == NSRange(location: end, length: 0))
        view.undoManager?.undo()
        #expect(view.sourceSelection == NSRange(location: 4, length: 3))
    }

    /// UIKit's own replacing doesn't call it, and a call has the keyboard drop the Shift a new item's first letter wants.
    @Test func commandWithTheKeyboardLeavesItsStateAlone() throws {
        let (view, controller) = Self.sourceView()
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController?.view.addSubview(view)
        controller.load("")
        #expect(view.becomeFirstResponder())
        defer { _ = view.resignFirstResponder() }
        let keyboard = KeyboardStub()
        view.inputDelegate = keyboard

        view.apply(SourceEdit(changes: [SourceEdit.Change(range: 0..<0, text: "- ")], selection: 2..<2), named: "Bulleted List")
        #expect(view.string == "- ")
        #expect(keyboard.calls == 0)
    }

    private static func sourceView() -> (SourceTextView, SourceEditorController) {
        let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
        let controller = SourceEditorController()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        controller.host = view
        return (view, controller)
    }

    /// `content` in a key window of its own: UIKit makes quotes smart on an iPhone only once the view has had the keyboard
    /// in one.
    private func showInKeyWindow(_ content: UIView) throws -> UIWindow {
        let window = try shownWindow()
        window.rootViewController?.view.addSubview(content)
        window.makeKey()
        return window
    }
}

/// Counts what a text view tells the keyboard.
private final class KeyboardStub: NSObject, UITextInputDelegate {
    private(set) var calls = 0

    func selectionWillChange(_ textInput: (any UITextInput)?) {
        calls += 1
    }

    func selectionDidChange(_ textInput: (any UITextInput)?) {
        calls += 1
    }

    func textWillChange(_ textInput: (any UITextInput)?) {
        calls += 1
    }

    func textDidChange(_ textInput: (any UITextInput)?) {
        calls += 1
    }

    func conversationContext(_ context: UIConversationContext?, didChange textInput: (any UITextInput)?) {}
}
