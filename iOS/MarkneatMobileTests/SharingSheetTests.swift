import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

@MainActor
struct SharingSheetTests {
    @Test func aPickedExtraIsHeardOnceTheSheetCloses() {
        var chosen: [SharingExtra] = []
        let (activities, completion) = SharingSheet.offering([.unavailable("Offline."), .exportPDF, .exportHTML]) { chosen.append($0) }

        #expect(activities.map(\.activityTitle) == ["Share with People…"])
        activities[0].perform()
        #expect(chosen.isEmpty)
        completion(activities[0].activityType, true, nil, nil)
        #expect(chosen == [.unavailable("Offline.")])
    }

    @Test func closingUnpickedChoosesNothing() {
        var chosen: [SharingExtra] = []
        let (_, completion) = SharingSheet.offering([.unavailable("Offline.")]) { chosen.append($0) }

        completion(nil, false, nil, nil)

        #expect(chosen.isEmpty)
    }
}
