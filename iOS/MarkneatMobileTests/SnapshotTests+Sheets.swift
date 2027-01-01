import MarkneatKit
import MarkneatTestSupport
import SwiftUI
import Testing
import UIKit

@testable import MarkneatMobile
@testable import MarkneatUI

extension SnapshotTests {
    @Test(arguments: [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge])
    func aSheetsAnswers(contentSize: UIContentSizeCategory) throws {
        let answers = VStack(spacing: 40) {
            SheetAnswers(action: "Create", isReady: true) {}
            SheetAnswers(action: "Create", isReady: false, canCancel: false) {}
        }
        .padding()

        try assertMobileSnapshot(answers, named: contentSize == .large ? nil : "largestText", contentSize: contentSize)
    }

    /// iPad only: an iPhone's sheet leaves its bottom inset room.
    @Test func aSheetFittedToItsFormOpensAtItsTop() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            return
        }
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let mobile = MobileServices(profile: profile, summarizer: UnavailableSummarizer())
        let model = WorkspaceWindowModel(workspace: .internal(.notes), services: mobile.services, editor: mobile.editor)
        let window = try shownWindow()
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(
            rootView: Color.clear.sheet(isPresented: .constant(true)) { WorkspaceNameSheet(renaming: nil, model: model) }
        )
        try await poll { window.rootViewController?.presentedViewController != nil }
        let sheet = try #require(window.rootViewController?.presentedViewController)
        await MobileSystem.transitionsEnd(in: window)
        try await poll { sheet.view.first(UITextField.self)?.isFirstResponder == true }
        let scroll = try #require(sheet.view.first(UIScrollView.self))
        // UIKit scrolls to the field a moment after it has the keyboard.
        for _ in 0 ..< 50 {
            try await Task.sleep(for: .milliseconds(10))
            #expect(scroll.contentOffset.y == -scroll.adjustedContentInset.top)
        }
        #expect(scroll.contentSize.height > 100)
    }
}
