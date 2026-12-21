import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// Welcome notes a Mac wrote from an earlier release's template before it first synced, on two Macs whose build knows
/// three releases' templates: the second rewords the line about sync, and the third adds two tips.
@MainActor
final class WelcomeTemplateSyncTests {
    nonisolated static let earlier = "# Welcome\n\n- one\n- sync once\n- three\n- four\n- five\n"
    nonisolated static let later = "# Welcome\n\n- one\n- sync everywhere\n- three\n- four\n- five\n"
    nonisolated static let latest = "# Welcome\n\n- one\n- sync everywhere\n- tip a\n- three\n- four\n- tip b\n- five\n"

    let cloud = SyncTestCloud()
    let macA: SyncTestMac
    let macB: SyncTestMac

    init() {
        macA = SyncTestMac(cloud: cloud, name: "Mac A", welcomeTemplates: [Self.earlier, Self.later, Self.latest])
        macB = SyncTestMac(cloud: cloud, name: "Mac B", welcomeTemplates: [Self.earlier, Self.later, Self.latest])
    }

    isolated deinit {
        macA.cleanUp()
        macB.cleanUp()
    }

    @Test(arguments: [earlier, later])
    func anEarlierReleasesUntouchedNotesGoesWhereNotesWasDeleted(welcome: String) async throws {
        await macA.start()
        let work = try macA.registry.create(named: "Work")
        await macA.sync()
        try macA.registry.delete(.notes)
        await macA.sync()
        await macA.sync()

        try macB.write(welcome, WelcomeTemplate.fileName)
        await macB.start()
        await macB.sync()
        try await waitUntil { self.macB.registry.workspace(.notes) == nil }

        #expect(macB.registry.workspaces.map(\.id) == [work.id])
        #expect(macB.trashed == ["Notes"])
        #expect(!cloud.zones.contains(.workspace(.notes)))
    }

    @Test(arguments: [earlier, later])
    func anEarlierReleasesUntouchedWelcomeDoesntComeBackWhereItWasDeleted(welcome: String) async throws {
        try macA.write("mine\n", "Mine.md")
        await macA.start()
        await macA.sync()
        try FileManager.default.removeItem(at: macA.folder().appendingPathComponent(WelcomeTemplate.fileName))
        await macA.sync()
        await macA.sync()

        try macB.write(welcome, WelcomeTemplate.fileName)
        await macB.start()
        await macB.sync()

        #expect(cloud.files(in: .notes) == ["Mine.md": "mine\n"])
        #expect(macB.trashed == [WelcomeTemplate.fileName])
    }

    nonisolated static let meetings = [
        WelcomeMeeting(onB: earlier, onA: later, merged: later),
        // An edit far from the line the later template rewrote takes none of its lines.
        WelcomeMeeting(
            onB: earlier.replacing("five", with: "five, mine"),
            onA: later,
            merged: earlier.replacing("five", with: "five, mine")
        ),
        WelcomeMeeting(
            onB: earlier.replacing("five", with: "five, mine"),
            onA: earlier.replacing("three", with: "three, theirs"),
            merged: earlier.replacing("three", with: "three, theirs").replacing("five", with: "five, mine")
        ),
        WelcomeMeeting(
            onB: earlier.replacing("three", with: "three, mine"),
            onA: later.replacing("five", with: "five, theirs"),
            merged: earlier.replacing("three", with: "three, mine").replacing("five", with: "five, theirs")
        ),
        // Merged over the older template first, the later one's lines win where neither note changed them.
        WelcomeMeeting(
            onB: earlier.replacing("four", with: "four, mine"),
            onA: later + "- end\n",
            merged: later.replacing("four", with: "four, mine") + "- end\n"
        ),
        WelcomeMeeting(
            onB: later.replacing("four", with: "four, mine"),
            onA: earlier + "- end\n",
            merged: later.replacing("four", with: "four, mine") + "- end\n"
        ),
        // As near the second template as the third, a tip deleted from the third stays deleted.
        WelcomeMeeting(
            onB: latest.replacing("- tip a\n", with: ""),
            onA: latest + "- end\n",
            merged: latest.replacing("- tip a\n", with: "") + "- end\n"
        )
    ]

    /// The account's Welcome note, from A, meeting the one B wrote before it first synced: an untouched template yields
    /// whole, B's first, and edits merge over the templates the notes came from, the older first.
    @Test(arguments: meetings)
    func welcomeNotesFromDifferentTemplatesMeet(meeting: WelcomeMeeting) async throws {
        try macA.write(meeting.onA, WelcomeTemplate.fileName)
        await macA.start()
        await macA.sync()
        try macB.write(meeting.onB, WelcomeTemplate.fileName)
        await macB.start()
        await macB.sync()
        await macA.sync()

        let expected = [WelcomeTemplate.fileName: meeting.merged]
        #expect(macB.files() == expected)
        #expect(cloud.files(in: .notes) == expected)
        #expect(macA.files() == expected)
    }

    @Test
    func aSyncedWelcomeWhoseAgreedTextWasntKeptMergesOverNoTemplate() async throws {
        let edited = Self.earlier + "- six\n"
        try macA.write(edited, WelcomeTemplate.fileName)
        await macA.start()
        await macA.sync()
        try macB.write(Self.earlier, WelcomeTemplate.fileName)
        await macB.start()
        await macB.sync()
        #expect(macB.read(WelcomeTemplate.fileName) == edited)
        // Keeping the agreed text is best effort.
        macB.sync.store?.setBaseContent(nil, for: .notesWelcome)

        try macA.write(edited + "- seven\n", WelcomeTemplate.fileName)
        await macA.sync()
        // Back to the template here, by deleting the line.
        try macB.write(Self.earlier, WelcomeTemplate.fileName)
        await macB.sync()

        #expect(macB.files() == [WelcomeTemplate.fileName: Self.earlier, "Welcome (Conflict from Mac A).md": edited + "- seven\n"])
    }

    @Test(arguments: [false, true])
    func anUntouchedWelcomeYieldsToALockedOne(lockedComesSecond: Bool) async throws {
        let (first, second) = lockedComesSecond ? (macB, macA) : (macA, macB)
        try macA.write("# Secret\n", WelcomeTemplate.fileName)
        try MarkdownFileStore.lock(macA.folder().appendingPathComponent(WelcomeTemplate.fileName), with: .unstretched())
        let locked = macA.files()
        try macB.write(Self.latest, WelcomeTemplate.fileName)
        await first.start()
        await first.sync()
        await second.start()
        await second.sync()
        await first.sync()

        #expect(macA.files() == locked)
        #expect(macB.files() == locked)
    }

    /// A locked note with another's lines merged in would never open again.
    @Test
    func aLockedWelcomeIsNeverMergedWithAnEditedOne() async throws {
        try macA.write("# Secret\n", WelcomeTemplate.fileName)
        try MarkdownFileStore.lock(macA.folder().appendingPathComponent(WelcomeTemplate.fileName), with: .unstretched())
        let locked = try #require(macA.read(WelcomeTemplate.fileName))
        await macA.start()
        await macA.sync()
        try macB.write(Self.latest + "- six\n", WelcomeTemplate.fileName)
        await macB.start()
        await macB.sync()

        #expect(Set(macB.files().values) == [locked, Self.latest + "- six\n"])
    }
}

/// B's Welcome note, A's, and what both end with.
struct WelcomeMeeting: Sendable {
    let onB: String
    let onA: String
    let merged: String
}
