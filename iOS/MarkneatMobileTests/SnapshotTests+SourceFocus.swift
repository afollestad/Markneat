import MarkneatEditorCore
import MarkneatTestSupport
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
}
