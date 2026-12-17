import Testing
import UIKit

@testable import MarkneatMobile

@MainActor
struct KeyboardInsetTests {
    private let scrollView = UIScrollView()
    private let bar = UIView()
    private let window: UIWindow
    private let barWindow: UIWindow
    private let inset: KeyboardInset

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        barWindow = UIWindow(windowScene: scene)
        scrollView.frame = window.bounds
        scrollView.contentSize = CGSize(width: window.bounds.width, height: 5000)
        scrollView.contentInsetAdjustmentBehavior = .never
        window.addSubview(scrollView)
        bar.frame = CGRect(x: 0, y: barWindow.bounds.maxY - 44, width: barWindow.bounds.width, height: 44)
        barWindow.addSubview(bar)
        inset = KeyboardInset(scrollView)
        inset.follow(bar)
    }

    /// With a hardware keyboard, the keyboard layout guide has no height to give.
    @Test func barInAnotherWindowInsetsTheContent() {
        scrollView.layoutIfNeeded()
        inset.update()
        #expect(scrollView.contentInset.bottom == 44)
    }

    @Test func insetHoldsStillAsTheContentScrolls() {
        var insets: Set<CGFloat> = []
        for step in 0..<600 {
            scrollView.contentOffset.y = CGFloat(step) / 3
            inset.update()
            insets.insert(scrollView.contentInset.bottom)
        }
        #expect(insets == [44])
    }

    @Test func barLeavingTakesTheInsetAway() {
        inset.update()
        #expect(scrollView.contentInset.bottom == 44)
        bar.removeFromSuperview()
        inset.update()
        #expect(scrollView.contentInset.bottom == 0)
    }
}
