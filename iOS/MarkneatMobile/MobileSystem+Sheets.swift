import UIKit

extension MobileSystem {
    func sheetsClose(in window: UIWindow) async -> Bool {
        // SwiftUI takes nothing to show before the commit that follows its own alert's end.
        await nextCommit(in: window)
        while !Task.isCancelled, let sheet = window.rootViewController?.presentedViewController {
            // Never `presentationController`'s, which a popover shown as a sheet leaves `nil`.
            if let container = sheet.activePresentationController?.containerView {
                await SheetMarker.leaves(container)
            } else {
                // UIKit makes it as the sheet starts to show.
                await nextCommit(in: window)
            }
            // The container goes just before UIKit lets go of the sheet.
            await Self.transitionsEnd(in: window)
        }
        return !Task.isCancelled
    }
}

/// Goes in a sheet's container, to hear it taken out of the window: UIKit tells nobody else of a sheet or alert that a
/// button or the app closed.
private final class SheetMarker: UIView {
    private var left: OnceResume?

    /// Returns once `container` leaves its window, or the task is cancelled.
    static func leaves(_ container: UIView) async {
        let marker = SheetMarker()
        marker.isHidden = true
        await withTaskCancellationHandler {
            _ = await withCheckedContinuation { continuation in
                container.addSubview(marker)
                // Only now: going in moves it too.
                marker.left = OnceResume(continuation)
            }
        } onCancel: {
            Task { @MainActor in marker.left?(false) }
        }
        marker.removeFromSuperview()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        left?(true)
    }
}
