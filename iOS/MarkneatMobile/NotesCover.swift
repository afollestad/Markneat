import UIKit

/// Covers a window that shows an unlocked note while its scene isn't active, sheets over the note included, so the app
/// switcher never pictures one: the relock, which saves first, may end after iOS takes its picture.
final class NotesCover {
    private let view = CoverView()
    private var observers: [any NSObjectProtocol] = []

    /// Follows `window`'s scene, asking `isNeeded` each time it stops being active.
    func follow(_ window: UIWindow, isNeeded: @escaping @MainActor () -> Bool) {
        stop()
        let center = NotificationCenter.default
        // The window may join another scene, so each notice is checked against the one it's in then.
        observers = [
            center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self, weak window] notice in
                let scene = notice.object as? UIScene
                MainActor.assumeIsolated {
                    if let window, scene === window.windowScene, isNeeded() {
                        self?.cover(window)
                    }
                }
            },
            center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { [weak self, weak window] notice in
                let scene = notice.object as? UIScene
                MainActor.assumeIsolated {
                    if scene === window?.windowScene {
                        self?.view.removeFromSuperview()
                    }
                }
            }
        ]
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        view.removeFromSuperview()
    }

    private func cover(_ window: UIWindow) {
        view.frame = window.bounds
        window.addSubview(view)
    }

    isolated deinit {
        stop()
    }
}

private final class CoverView: UIView {
    init() {
        super.init(frame: .zero)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backgroundColor = .systemBackground
        accessibilityViewIsModal = true
        let symbol = UIImageView(image: UIImage(systemName: "lock.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .largeTitle)))
        symbol.tintColor = .secondaryLabel
        symbol.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbol)
        NSLayoutConstraint.activate([
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Not decoded")
    }
}
