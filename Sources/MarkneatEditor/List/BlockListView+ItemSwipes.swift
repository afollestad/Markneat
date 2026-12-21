import AppKit
import MarkneatEditorCore

/// A two-finger sideways swipe on a list item moves it a level (`BlockListEngine.shiftItems(atLeaf:outward:)`): toward
/// the trailing edge in, toward the leading edge out.
extension BlockListView {
    /// Watches the window's scroll events for swipes on list items before the list sees them, as a `scrollWheel` override
    /// would turn off responsive scrolling (`listKeepsResponsiveScrolling`); `wantsForwardedScrollEvents` hands on only
    /// gestures AppKit has locked sideways, which it does too late for a swipe.
    func followItemSwipes() {
        if let itemSwipeMonitor {
            NSEvent.removeMonitor(itemSwipeMonitor)
            self.itemSwipeMonitor = nil
        }
        guard window != nil else {
            return
        }
        itemSwipeMonitor = LocalEventMonitors.add(matching: .scrollWheel) { [weak self] event in
            // A sheet or alert blocks clicks and keys on the document, but not this monitor.
            guard let self, let window, event.window === window, window.attachedSheet == nil, NSApp.modalWindow == nil,
                  !isHiddenOrHasHiddenAncestor else {
                return false
            }
            return tookItemSwipe(event)
        }
    }

    /// Whether `event` went to a swipe on a list item, rather than on to scrolling.
    func tookItemSwipe(_ event: NSEvent) -> Bool {
        tookItemSwipe(ItemSwipeTracker.Scroll(event)) {
            // Not over a view on the blocks, such as the link card or the find bar.
            let hit = window?.contentView?.superview?.hitTest(event.locationInWindow)
            return hit?.isDescendant(of: canvas) == true ? canvas.convert(event.locationInWindow, from: nil) : nil
        }
    }

    /// Whether `scroll`, at the point in the canvas `point` gives (nil off it), went to a swipe on a list item.
    func tookItemSwipe(_ scroll: ItemSwipeTracker.Scroll, at point: () -> CGPoint?) -> Bool {
        let verdict = itemSwipes.track(scroll) {
            point().flatMap { swipableLeaf(at: $0) == nil ? nil : $0 }
        }
        switch verdict {
        case .pass:
            return false
        case .swallow:
            return true
        case let .shift(point, towardRight):
            swiped(at: point, outward: towardRight == (userInterfaceLayoutDirection == .rightToLeft))
            return true
        }
    }

    /// Moves the item at `point`, in the canvas, a level: a beep when it can't, as Tab gives.
    func swiped(at point: CGPoint, outward: Bool) {
        guard let leaf = swipableLeaf(at: point) else {
            return
        }
        if engine.shiftItems(atLeaf: leaf, outward: outward) {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        } else {
            beep()
        }
    }

    private func swipableLeaf(at point: CGPoint) -> Int? {
        canvas.checkbox(at: point) == nil ? engine.swipableLeaf(at: point) : nil
    }
}

/// Which scroll events make a swipe on a list item, one gesture at a time: the gesture's first move decides, and one
/// that's taken moves its item once, its momentum going nowhere.
struct ItemSwipeTracker {
    struct Scroll: Equatable {
        var phase: NSEvent.Phase
        var momentumPhase: NSEvent.Phase
        var delta: CGVector
        var isPrecise: Bool
        /// Natural scrolling: the deltas follow the fingers, rather than the scroll.
        var isInverted: Bool
    }

    enum Verdict: Equatable {
        case pass
        case swallow
        case shift(point: CGPoint, towardRight: Bool)
    }

    /// How far the fingers go sideways before the item moves, in points.
    static let threshold: CGFloat = 40

    private enum State {
        /// No gesture, or one that hasn't moved yet; `passedStart` whether the list saw it begin.
        case idle(passedStart: Bool)
        case scrolling
        /// `passedStart` gets the gesture's end to the list too, which would otherwise see one begin and never end.
        case claimed(point: CGPoint, travel: CGFloat, shifted: Bool, passedStart: Bool)
        /// A claimed gesture's fingers are up: its momentum is still its own.
        case coasting
    }

    private var state = State.idle(passedStart: false)

    /// What `scroll` does; `claim` gives where it is in the canvas, if a swipe there would move an item.
    mutating func track(_ scroll: Scroll, claim: () -> CGPoint?) -> Verdict {
        guard scroll.momentumPhase.isEmpty else {
            if case .coasting = state {
                return .swallow
            }
            return .pass
        }
        // A mouse wheel's click.
        guard !scroll.phase.isEmpty else {
            return .pass
        }
        let starts = !scroll.phase.isDisjoint(with: [.mayBegin, .began])
        let ends = !scroll.phase.isDisjoint(with: [.ended, .cancelled])
        switch state {
        case .coasting:
            state = .idle(passedStart: false)
        case .scrolling, .claimed:
            if starts {
                state = .idle(passedStart: false)
            }
        case .idle:
            break
        }
        if case let .idle(passedStart) = state, !ends, scroll.delta != .zero {
            let (deltaX, deltaY) = (scroll.delta.dx, scroll.delta.dy)
            if scroll.isPrecise, abs(deltaX) > 2 * abs(deltaY), let point = claim() {
                state = .claimed(point: point, travel: 0, shifted: false, passedStart: passedStart)
            } else {
                state = .scrolling
            }
        }
        guard case let .claimed(point, travel, shifted, passedStart) = state else {
            if ends {
                state = .idle(passedStart: false)
            } else if starts, case .idle = state {
                state = .idle(passedStart: true)
            }
            return .pass
        }
        if ends {
            state = .coasting
            return passedStart ? .pass : .swallow
        }
        let moved = travel + (scroll.isInverted ? scroll.delta.dx : -scroll.delta.dx)
        let shifts = !shifted && abs(moved) >= Self.threshold
        state = .claimed(point: point, travel: moved, shifted: shifted || shifts, passedStart: passedStart)
        return shifts ? .shift(point: point, towardRight: moved > 0) : .swallow
    }
}

extension ItemSwipeTracker.Scroll {
    init(_ event: NSEvent) {
        self.init(
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            delta: CGVector(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY),
            isPrecise: event.hasPreciseScrollingDeltas,
            isInverted: event.isDirectionInvertedFromDevice
        )
    }
}
