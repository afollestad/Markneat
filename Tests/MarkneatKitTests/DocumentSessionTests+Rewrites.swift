import Foundation
import Testing

@testable import MarkneatKit
import MarkneatTestSupport

/// A rewrite of a note's links Markneat makes as what they point at moves (`RewriteExpectations`), landing over
/// unsaved edits: merged into them by lines, rather than held as a conflict a choice would lose half of.
extension DocumentSessionTests {
    private static let linked = "# Title\n\nBody\n\n[o](Other.md)\n"
    private static let rewritten = "# Title\n\nBody\n\n[o](Archive/Other.md)\n"

    private func openExpecting(
        _ rewrites: RewriteExpectations,
        in folder: TemporaryFolder,
        clock: ManualClock
    ) async throws -> (DocumentSession, URL) {
        let url = try folder.write(Self.linked, to: "Note.md")
        let session = DocumentSession(url: url, clock: clock, rewrites: rewrites)
        await session.open()
        return (session, url)
    }

    /// Edits to other lines than the rewrite's keep, unsaved over it; saving writes both.
    @Test
    func anExpectedRewriteMergesIntoUnsavedEdits() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let rewrites = RewriteExpectations()
        let (session, url) = try await openExpecting(rewrites, in: folder, clock: clock)

        session.edit { $0.setBody("Mine") }
        rewrites.expect(rewriting: Array(Self.linked.utf8), into: Array(Self.rewritten.utf8), at: url, renames: [], isLocked: false)
        try coordinatedWrite(Self.rewritten, to: url)
        try await waitUntil { session.reloadCount > 0 || session.hasConflict }

        #expect(!session.hasConflict)
        #expect(session.hasUnsavedChanges)
        #expect(session.bodyText(at: 1) == "Mine")
        await session.flush()
        #expect(try contents(of: url) == "# Title\n\nMine\n\n[o](Archive/Other.md)\n")
        await session.close()
    }

    /// One nobody expected, or one touching the lines the edits changed, is a conflict as any change on disk is.
    @Test(arguments: [false, true])
    func anUnexpectedOrOverlappingRewriteIsAConflict(expected: Bool) async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let rewrites = RewriteExpectations()
        let (session, url) = try await openExpecting(rewrites, in: folder, clock: clock)

        session.edit { $0.replaceContent(at: 2, with: .inline(InlineContent(plain: "mine"))) }
        if expected {
            rewrites.expect(rewriting: Array(Self.linked.utf8), into: Array(Self.rewritten.utf8), at: url, renames: [], isLocked: false)
        }
        try coordinatedWrite(Self.rewritten, to: url)
        try await waitUntil { session.hasConflict }
        #expect(try contents(of: url) == Self.rewritten)
        await session.close(discardingChanges: true)
    }

    /// A rewrite of text the session's document wasn't built from (another writer's change, landed first) isn't merged:
    /// the edits' merge would revert that change. It's a conflict.
    @Test
    func aRewriteOfAnotherVersionIsAConflict() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let clock = ManualClock()
        let rewrites = RewriteExpectations()
        let (session, url) = try await openExpecting(rewrites, in: folder, clock: clock)
        let theirs = "# Their title\n\nBody\n\n[o](Other.md)\n"
        let rewritten = "# Their title\n\nBody\n\n[o](Archive/Other.md)\n"

        session.edit { $0.setBody("Mine") }
        rewrites.expect(rewriting: Array(theirs.utf8), into: Array(rewritten.utf8), at: url, renames: [], isLocked: false)
        try coordinatedWrite(rewritten, to: url)
        try await waitUntil { session.hasConflict }
        await session.close(discardingChanges: true)
    }

    /// Past its limit, the oldest rewrites are let go of first, the newest kept; one expected again counts as new.
    @Test
    func expectationsLetTheOldestGo() {
        let rewrites = RewriteExpectations(byteLimit: 10)
        func expect(_ text: String) {
            let note = URL(fileURLWithPath: "/Note.md")
            rewrites.expect(rewriting: Array(text.utf8), into: Array((text + "!").utf8), at: note, renames: [], isLocked: false)
        }
        func base(_ text: String) -> [UInt8]? {
            rewrites.base(of: MarkdownFileStore.digest(ofText: Array((text + "!").utf8)), over: MarkdownFileStore.digest(ofText: Array(text.utf8)))
        }
        expect("one 1")
        expect("two 2")
        rewrites.take(MarkdownFileStore.digest(ofText: Array("one 1!".utf8)), over: MarkdownFileStore.digest(ofText: Array("one 1".utf8)))
        expect("one 1")
        expect("three")
        #expect(base("two 2") == nil)
        #expect(base("one 1") == Array("one 1".utf8))
        #expect(base("three") == Array("three".utf8))
    }

    /// Two notes holding the same text, rewritten the same way, each take the rewrite: one note's taking it doesn't
    /// leave the other's a conflict.
    @Test
    func aRewriteExpectedTwiceIsTakenTwice() {
        let rewrites = RewriteExpectations()
        let base = Array("[i](../Index.md)\n".utf8)
        let rewritten = Array("[i](../../Index.md)\n".utf8)
        for name in ["One.md", "Two.md"] {
            rewrites.expect(rewriting: base, into: rewritten, at: URL(fileURLWithPath: "/" + name), renames: [], isLocked: false)
        }
        let digest = MarkdownFileStore.digest(ofText: rewritten)
        let over = MarkdownFileStore.digest(ofText: base)
        rewrites.take(digest, over: over)
        #expect(rewrites.base(of: digest, over: over) == base)
        rewrites.take(digest, over: over)
        #expect(rewrites.base(of: digest, over: over) == nil)
    }

    /// A file is at or inside an item through symbolic links, and the item itself counts.
    @Test
    func aFileIsWithinTheItemItsAtOrInside() throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let note = try folder.write("# N\n", to: "Trips/Japan.md")
        let trips = folder.url.appendingPathComponent("Trips")
        let link = folder.url.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "Trips")
        #expect(DocumentSessionRegistry.isAt(link.appendingPathComponent("Japan.md"), orWithin: trips))
        #expect(DocumentSessionRegistry.isAt(note, orWithin: note))
        #expect(!DocumentSessionRegistry.isAt(note, orWithin: folder.url.appendingPathComponent("Trip")))
        #expect(!DocumentSessionRegistry.isAt(folder.url.appendingPathComponent("Tripsy.md"), orWithin: trips))
    }
}
