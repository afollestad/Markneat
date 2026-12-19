import Foundation
@testable import MarkneatAppCore
@testable import MarkneatUI
import Testing

@testable import Markneat
@testable import MarkneatKit

struct NoteShareStatusTests {
    private static let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private static let owner = SharePerson(name: nil, role: .owner, canEdit: true, hasAccepted: true, isCurrentUser: true)

    private static func person(_ name: String?, contact: String? = nil, canEdit: Bool = true, hasAccepted: Bool = true) -> SharePerson {
        SharePerson(name: name, contact: contact, role: .participant, canEdit: canEdit, hasAccepted: hasAccepted)
    }

    private static func sharing(
        _ people: [SharePerson], count: Int? = nil, byLink: Bool = false, edits: [ShareEdit] = []
    ) -> NoteShareStatus {
        let members = people.isEmpty ? [] : [owner] + people
        return NoteShareStatus(
            side: .sharing(count: count ?? people.count), people: members, byLink: byLink, linkCanEdit: false, edits: edits, now: now
        )
    }

    private static func received(
        ownerName: String? = "Aidan", isReadOnly: Bool = false, canInvite: Bool = false, isDetached: Bool = false, people: [SharePerson] = []
    ) -> NoteShareStatus {
        NoteShareStatus(
            side: .received(ownerName: ownerName, isReadOnly: isReadOnly, canInvite: canInvite, isDetached: isDetached),
            people: people, byLink: true, linkCanEdit: true, edits: [], now: now
        )
    }

    struct OwnerCase: Sendable {
        let names: [String?]
        var count: Int?
        var byLink = false
        let summary: String
    }

    @Test(arguments: [
        OwnerCase(names: [], count: 0, summary: "Shared"),
        OwnerCase(names: [], count: 2, summary: "Shared with 2 people"),
        OwnerCase(names: [], count: 0, byLink: true, summary: "Shared with anyone with the link"),
        OwnerCase(names: ["Ann"], summary: "Shared with Ann"),
        OwnerCase(names: ["Ann", "Ben"], summary: "Shared with Ann and Ben"),
        OwnerCase(names: ["Ann", "Ben", "Cy"], summary: "Shared with Ann, Ben and Cy"),
        OwnerCase(names: ["Ann", "Ben", "Cy", "Dee", "Eve"], summary: "Shared with Ann, Ben and 3 others"),
        OwnerCase(names: ["Ann", nil], summary: "Shared with Ann and 1 other"),
        OwnerCase(names: [nil, nil], summary: "Shared with 2 people")
    ])
    func theOwnersSummaryNamesWhomItReaches(_ example: OwnerCase) {
        let status = Self.sharing(example.names.map { Self.person($0) }, count: example.count, byLink: example.byLink)

        #expect(status.summary == example.summary)
    }

    @Test
    func anOwnersInvitationWithNoNameShowsWhereItWent() {
        let status = Self.sharing([Self.person(nil, contact: "ann@example.com", canEdit: false, hasAccepted: false)])

        #expect(status.summary == "Shared with ann@example.com")
        #expect(status.personRows == [
            .init(name: "You", isCurrentUser: true, detail: "Owner"),
            .init(name: "ann@example.com", isCurrentUser: false, detail: "Invited · View only")
        ])
        #expect(status.linkAccess == "Only people invited can open it")
    }

    struct RecipientCase: Sendable {
        let ownerName: String?
        var isReadOnly = false
        var isDetached = false
        let summary: String
    }

    @Test(arguments: [
        RecipientCase(ownerName: "Aidan", summary: "Shared by Aidan"),
        RecipientCase(ownerName: "Aidan", isReadOnly: true, summary: "Shared by Aidan · view only"),
        RecipientCase(ownerName: nil, isReadOnly: true, summary: "Shared with you · view only"),
        RecipientCase(ownerName: "Aidan", isDetached: true, summary: "No longer shared with you")
    ])
    func aRecipientsSummaryNamesTheOwner(_ example: RecipientCase) {
        let status = Self.received(ownerName: example.ownerName, isReadOnly: example.isReadOnly, isDetached: example.isDetached)

        #expect(status.summary == example.summary)
        #expect(status.isDetached == example.isDetached)
    }

    @Test
    func aRecipientSeesTheOwnerThemselvesAndACountOfInvitations() {
        let note = ReceivedNote(
            ownerName: nil, isReadOnly: false, canInvite: false, isDetached: false,
            members: [
                SharePerson(name: "Aidan", role: .owner, canEdit: true, hasAccepted: true),
                SharePerson(name: nil, role: .participant, canEdit: true, hasAccepted: true, isCurrentUser: true),
                Self.person("Ben", canEdit: false),
                Self.person(nil, hasAccepted: true),
                Self.person(nil, hasAccepted: false)
            ],
            share: SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "share")
        )
        let status = NoteShareStatus(note, edits: [], now: Self.now)

        #expect(status.summary == "Shared by Aidan")
        #expect(status.personRows == [
            .init(name: "Aidan", isCurrentUser: false, detail: "Owner"),
            .init(name: "You", isCurrentUser: true, detail: "Can edit"),
            .init(name: "Ben", isCurrentUser: false, detail: "View only"),
            .init(name: "Someone", isCurrentUser: false, detail: "Can edit"),
            .init(name: "1 invited", isCurrentUser: false, detail: nil)
        ])
    }

    @Test
    func anOwnerNoOneNamesReadsAsTheOwner() {
        let note = ReceivedNote(
            ownerName: nil, isReadOnly: false, canInvite: false, isDetached: false,
            members: [
                SharePerson(name: nil, role: .owner, canEdit: true, hasAccepted: true),
                SharePerson(name: nil, role: .participant, canEdit: true, hasAccepted: true, isCurrentUser: true)
            ],
            share: SyncRecordID(zone: .shared(owner: "owner", workspace: .notes), name: "share")
        )
        let edits = [
            ShareEdit(name: nil, isCurrentUser: false, isOwner: true, date: Self.now - 150),
            ShareEdit(name: nil, isCurrentUser: false, date: Self.now - 7200)
        ]
        let status = NoteShareStatus(note, edits: edits, now: Self.now)

        #expect(status.line == "Shared with you · The owner edited 2 min ago")
        #expect(status.personRows == [
            .init(name: "Owner", isCurrentUser: false, detail: nil),
            .init(name: "You", isCurrentUser: true, detail: "Can edit")
        ])
        #expect(status.editRows == [.init(name: "Owner", when: "2 min ago"), .init(name: "Someone", when: "2 hr ago")])
    }

    @Test
    func onlyThoseWhoCanInviteSeeWhatTheLinkLetsPeopleDo() {
        #expect(Self.received(canInvite: false).linkAccess == nil)
        #expect(Self.received(canInvite: true).linkAccess == "Anyone with the link can edit")
        #expect(Self.received(canInvite: true, isDetached: true).linkAccess == nil)
        #expect(Self.sharing([Self.person("Ann")], byLink: true).linkAccess == "Anyone with the link can view")
    }

    @Test
    func theLineAddsWhoEditedLastAndTheRowsListEachEdit() {
        let edits = [
            ShareEdit(name: "Ann", isCurrentUser: false, date: Self.now - 150),
            ShareEdit(name: "Aidan", isCurrentUser: true, date: Self.now - 7200),
            ShareEdit(name: nil, isCurrentUser: false, date: Self.now - 3 * 86400)
        ]
        let status = Self.sharing([Self.person("Ann")], edits: edits)

        #expect(status.line == "Shared with Ann · Ann edited 2 min ago")
        #expect(status.editRows == [
            .init(name: "Ann", when: "2 min ago"), .init(name: "You", when: "2 hr ago"), .init(name: "Someone", when: "3 days ago")
        ])
        #expect(Self.sharing([Self.person("Ann")], edits: Array(edits.dropFirst())).lastEdit == "You edited 2 hr ago")
        #expect(Self.sharing([Self.person("Ann")]).line == "Shared with Ann")
    }

    @Test(arguments: [
        (-30.0, "just now"), (59, "just now"), (60, "1 min ago"), (3599, "59 min ago"), (3600, "1 hr ago"),
        (86400, "yesterday"), (6 * 86400, "6 days ago")
    ] as [(TimeInterval, String)])
    func editTimesReadAsHowLongAgo(seconds: TimeInterval, when: String) {
        #expect(NoteShareStatus.when(Self.now - seconds, now: Self.now, inSentence: true) == when)
    }

    @Test
    func daysCountByTheCalendar() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 0, minute: 30)))
        let lateMonday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 23)))
        let earlyTuesday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 0, minute: 10)))

        #expect(NoteShareStatus.when(lateMonday, now: now, inSentence: true, calendar: calendar) == "2 days ago")
        #expect(NoteShareStatus.when(earlyTuesday, now: now, inSentence: true, calendar: calendar) == "yesterday")
    }

    @Test
    func anEditEarlyOnTheDayClocksGoBackReadsInHoursThatNight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let edit = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 0, minute: 10)))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 23, minute: 50)))

        #expect(NoteShareStatus.when(edit, now: now, inSentence: true, calendar: calendar) == "24 hr ago")
    }

    @Test
    func anEditOverAWeekOldReadsAsItsDay() {
        let date = Self.now - 8 * 86400

        #expect(NoteShareStatus.when(date, now: Self.now, inSentence: true) == "on " + NoteShareStatus.when(date, now: Self.now, inSentence: false))
        #expect(!NoteShareStatus.when(date, now: Self.now, inSentence: false).contains("ago"))
    }
}
