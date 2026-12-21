import AppKit
import Testing

@testable import MarkneatEditor

struct ItemSwipeTrackerTests {
    private static let start = CGPoint(x: 10, y: 20)

    private static func scroll(
        _ phase: NSEvent.Phase, deltaX: CGFloat = 0, deltaY: CGFloat = 0, momentum: NSEvent.Phase = [], precise: Bool = true,
        inverted: Bool = true
    ) -> ItemSwipeTracker.Scroll {
        ItemSwipeTracker.Scroll(
            phase: phase, momentumPhase: momentum, delta: CGVector(dx: deltaX, dy: deltaY), isPrecise: precise, isInverted: inverted
        )
    }

    private static func verdicts(_ scrolls: [ItemSwipeTracker.Scroll], claims: Bool = true) -> [ItemSwipeTracker.Verdict] {
        var tracker = ItemSwipeTracker()
        return scrolls.map { tracker.track($0) { claims ? start : nil } }
    }

    @Test(arguments: [true, false])
    func aSidewaysGestureShiftsOnceWithItsFingers(inverted: Bool) {
        let sign: CGFloat = inverted ? 1 : -1
        let verdicts = Self.verdicts([
            Self.scroll(.mayBegin, inverted: inverted),
            Self.scroll(.began, inverted: inverted),
            Self.scroll(.changed, deltaX: 25 * sign, deltaY: 2, inverted: inverted),
            Self.scroll(.changed, deltaX: 25 * sign, inverted: inverted),
            Self.scroll(.changed, deltaX: 60 * sign, inverted: inverted),
            Self.scroll(.changed, deltaX: -200 * sign, inverted: inverted),
            Self.scroll(.ended, inverted: inverted),
            Self.scroll([], deltaX: 30 * sign, momentum: .began, inverted: inverted),
            Self.scroll([], momentum: .ended, inverted: inverted)
        ])
        #expect(verdicts == [
            .pass, .pass, .swallow, .shift(point: Self.start, towardRight: true), .swallow, .swallow, .pass, .swallow, .swallow
        ])
    }

    /// The list saw no start when the gesture's first event moved it, so it sees no end either.
    @Test
    func aGestureClaimedAtItsStartSwallowsItsEnd() {
        let verdicts = Self.verdicts([Self.scroll(.began, deltaX: -50), Self.scroll(.ended)])
        #expect(verdicts == [.shift(point: Self.start, towardRight: false), .swallow])
    }

    @Test
    func scrollsThatArentAnItemSwipePassThrough() {
        let vertical = [Self.scroll(.began), Self.scroll(.changed, deltaX: 10, deltaY: 6), Self.scroll(.changed, deltaX: 80), Self.scroll(.ended)]
        #expect(Self.verdicts(vertical) == [.pass, .pass, .pass, .pass])
        #expect(Self.verdicts([Self.scroll([], deltaX: 80), Self.scroll([], deltaX: 80)]) == [.pass, .pass])
        #expect(Self.verdicts([Self.scroll(.began, deltaX: 80, precise: false)]) == [.pass])
        #expect(Self.verdicts([Self.scroll(.began), Self.scroll(.changed, deltaX: 80)], claims: false) == [.pass, .pass])
        // Its momentum too.
        #expect(Self.verdicts(vertical + [Self.scroll([], deltaX: 80, momentum: .began)]).last == .pass)
    }

    @Test
    func aShortGestureMovesNothingAndTheNextStartsAfresh() {
        let verdicts = Self.verdicts([
            Self.scroll(.began), Self.scroll(.changed, deltaX: 30), Self.scroll(.ended),
            Self.scroll(.began), Self.scroll(.changed, deltaX: 1, deltaY: 5), Self.scroll(.changed, deltaX: 80), Self.scroll(.ended)
        ])
        #expect(verdicts == [.pass, .swallow, .pass, .pass, .pass, .pass, .pass])
    }
}
