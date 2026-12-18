import CoreGraphics
import Testing

@testable import Markneat

/// `sidebarAutoscrollVelocity`, over a list showing 400pt with the default 32pt bands and 12pt top speed.
@MainActor
struct SidebarAutoscrollTests {
    private let viewport = CGRect(x: 0, y: 100, width: 200, height: 400)

    private func velocity(at pointer: CGFloat, from start: CGFloat? = nil) -> CGFloat {
        sidebarAutoscrollVelocity(location: CGPoint(x: 50, y: pointer), viewport: viewport, start: start.map { CGPoint(x: 50, y: $0) })
    }

    @Test
    func aDragStartedNearTheTopScrollsUpOnlyOnceItPassesWhereItStarted() {
        #expect(velocity(at: 112, from: 110) == 0)
        #expect(velocity(at: 110, from: 110) == 0)
        #expect(velocity(at: 105, from: 110) == -6)
        #expect(velocity(at: 100, from: 110) == -12)
        #expect(velocity(at: 495, from: 110) > 0, "The other edge keeps its whole band")
    }

    @Test
    func aDragStartedNearTheBottomScrollsDownOnlyOnceItPassesWhereItStarted() {
        #expect(velocity(at: 488, from: 490) == 0)
        #expect(velocity(at: 495, from: 490) == 6)
        #expect(velocity(at: 500, from: 490) == 12)
        #expect(velocity(at: 105, from: 490) < 0)
    }

    @Test(arguments: [nil, CGFloat(300)])
    func aDragStartedOutsideTheBandsScrollsAcrossThem(start: CGFloat?) {
        #expect(velocity(at: 116, from: start) == -6)
        #expect(velocity(at: 484, from: start) == 6)
        #expect(velocity(at: 300, from: start) == 0)
        #expect(velocity(at: 90, from: start) == -12)
        #expect(velocity(at: 510, from: start) == 12)
    }

    /// The pointer is still over the list there, under the bar the list scrolls beneath.
    @Test
    func aDragStartedAboveTheVisibleTopScrollsUpOnlyPastWhereItStarted() {
        #expect(velocity(at: 105, from: 99) == 0)
        #expect(velocity(at: 99.5, from: 99) == 0)
        #expect(velocity(at: 99, from: 99) == 0)
        #expect(velocity(at: 95, from: 99) == -12)
    }

    @Test
    func aPointerBesideTheListDoesNotScroll() {
        #expect(sidebarAutoscrollVelocity(location: CGPoint(x: 250, y: 90), viewport: viewport) == 0)
    }
}
