import UIKit

/// Insets a scroll view's content above the keyboard and the bar over it, which the document pane runs under
/// (`runsUnderKeyboard()`).
@MainActor
final class KeyboardInset {
    private let probe = UIView()
    private weak var scrollView: UIScrollView?
    private weak var bar: UIView?

    init(_ scrollView: UIScrollView) {
        self.scrollView = scrollView
        // Measured from the view's foot, like the bar, not its safe area's.
        scrollView.keyboardLayoutGuide.usesBottomSafeArea = false
        probe.isHidden = true
        probe.isUserInteractionEnabled = false
        probe.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(probe)
        let foot = probe.bottomAnchor.constraint(equalTo: scrollView.frameLayoutGuide.bottomAnchor)
        // Gives way while the keyboard is below the view, as an undocked one's guide is.
        foot.priority = .defaultHigh
        NSLayoutConstraint.activate([
            probe.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor),
            probe.widthAnchor.constraint(equalToConstant: 0),
            probe.topAnchor.constraint(equalTo: scrollView.keyboardLayoutGuide.topAnchor),
            probe.heightAnchor.constraint(greaterThanOrEqualToConstant: 0),
            foot
        ])
    }

    /// Takes in the keyboard bar the view shows (`KeyboardBar`), which a hardware keyboard's guide leaves out.
    func follow(_ bar: UIView?) {
        self.bar = bar
        (bar as? KeyboardBar)?.moved = { [weak scrollView] in
            scrollView?.setNeedsLayout()
        }
    }

    /// Reads the probe's frame, so only after the scroll view's own `super.layoutSubviews()` has placed it.
    func update() {
        guard let scrollView else {
            return
        }
        let overlap = max(probe.frame.height, barOverlap(in: scrollView))
        // Less what UIKit adds on its own, the safe area as the view's adjustment behavior takes it.
        let bottom = max(0, overlap - (scrollView.adjustedContentInset.bottom - scrollView.contentInset.bottom))
        if scrollView.contentInset.bottom != bottom {
            scrollView.contentInset.bottom = bottom
            scrollView.verticalScrollIndicatorInsets.bottom = bottom
        }
    }

    /// How far the bar reaches up over the view, through the screen: it sits in the keyboard's window.
    private func barOverlap(in scrollView: UIScrollView) -> CGFloat {
        guard let bar, let screen = bar.window?.screen, scrollView.window?.screen === screen else {
            return 0
        }
        let frame = scrollView.convert(bar.convert(bar.bounds, to: screen.coordinateSpace), from: screen.coordinateSpace)
        guard frame.intersects(scrollView.bounds) else {
            return 0
        }
        // To the pixel: the scroll offset's rounding error, unrounded, would shrink the view a hair as it scrolls, and
        // a shrinking editor scrolls back to the caret (`BlockListUIView`, `SourceTextView`).
        let scale = screen.scale
        return ((scrollView.bounds.maxY - frame.minY) * scale).rounded() / scale
    }
}
