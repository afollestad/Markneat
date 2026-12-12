import Foundation
import MarkneatKit
import Testing

struct AppGroupTests {
    /// The storage `MobileServices` opens the app on, which it can't run without.
    @Test func buildIsEntitledToItsAppGroup() {
        let group = "group." + (Bundle.main.bundleIdentifier ?? "")
        #expect(AppStorageProfile.appGroup(group) != nil)
    }
}
