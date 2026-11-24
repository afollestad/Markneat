import AppKit

/// A vertical scroller that reports when the person is dragging its knob, so anchor correction stays out of the way:
/// moving the content under a dragged knob would make it jump against the pointer.
final class BlockListScroller: NSScroller {
    private(set) var isTrackingKnob = false
    /// Stands in for AppKit's knob-tracking loop, which waits for the pointer's release and so hangs a test that has
    /// none to give: handed the mouse-down, it returns when the drag ends.
    var knobTracking: ((NSEvent) -> Void)?

    override static var isCompatibleWithOverlayScrollers: Bool { true }

    override func trackKnob(with event: NSEvent) {
        isTrackingKnob = true
        defer { isTrackingKnob = false }
        if let knobTracking {
            knobTracking(event)
        } else {
            super.trackKnob(with: event)
        }
    }
}
