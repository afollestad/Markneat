import Foundation
import MarkneatKit
import MarkneatWidgetData
import Testing

struct AppGroupTests {
    /// The storage `MobileServices` opens the app on, which it can't run without, and the widgets read.
    @Test func buildIsEntitledToItsAppGroup() throws {
        let group = try #require(WidgetEnvironment.main?.appGroup)
        #expect(AppStorageProfile.appGroup(group, systemTrash: SystemTrash()) != nil)
    }
}
