import MarkneatEditorCore
import MarkneatTestSupport
import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    @Test func sourceFocusWaitsForTheWindow() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let controller = SourceEditorController()
        let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
        controller.host = view
        controller.focus()

        window.rootViewController?.view.addSubview(view)
        try await waitUntil { view.isFirstResponder }
    }

    @Test func aReadOnlySourceViewHoldsTheKeyboardWithoutTyping() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let view = SourceTextView(theme: SourceTheme(accent: .systemPink))
        window.rootViewController?.view.addSubview(view)
        view.isEditable = false
        #expect(view.becomeFirstResponder())
        #expect(!window.keyboardTakesTyping)
        view.isEditable = true
        #expect(view.becomeFirstResponder())
        #expect(window.keyboardTakesTyping)
    }
}
