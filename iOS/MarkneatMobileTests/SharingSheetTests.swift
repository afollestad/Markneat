import MarkneatUI
import Testing
import UIKit

@testable import MarkneatMobile

@MainActor
struct SharingSheetTests {
    @Test func aPickedExtraIsHeardOnceTheSheetCloses() {
        var chosen: [SharingExtra] = []
        let extras: [SharingExtra] = [.unavailable("Offline."), .exportPDF, .exportHTML, .print]
        let (activities, completion) = SharingSheet.offering(extras) { chosen.append($0) }

        #expect(activities.map(\.activityTitle) == ["Share with People…", "Export as PDF…", "Export as HTML…", "Print…"])
        activities[2].perform()
        #expect(chosen.isEmpty)
        completion(activities[2].activityType, true, nil, nil)
        #expect(chosen == [.exportHTML])
    }

    @Test func closingUnpickedChoosesNothing() {
        var chosen: [SharingExtra] = []
        let (_, completion) = SharingSheet.offering([.unavailable("Offline.")]) { chosen.append($0) }

        completion(nil, false, nil, nil)

        #expect(chosen.isEmpty)
    }
}
