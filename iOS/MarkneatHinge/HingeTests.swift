import Foundation
import Testing
import XCUIAutomation

/// No test of the app: `set_hinge` (`scripts/lib/ios.sh`) runs it to fold or unfold an iPhone Duo simulator.
@MainActor
struct HingeTests {
    @Test
    func movesToTheAngleAsked() throws {
        let degrees = try #require(ProcessInfo.processInfo.environment["HINGE_DEGREES"].flatMap(Double.init))
        let hinge = try #require(XCUIDevice.shared.hinge, "This simulator has no hinge.")
        hinge.angle = degrees * .pi / 180
    }
}
