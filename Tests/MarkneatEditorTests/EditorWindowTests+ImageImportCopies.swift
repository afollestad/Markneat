import AppKit
import MarkneatKit
import MarkneatTestSupport
import Observation
import Testing

@testable import MarkneatEditor

/// Images brought in while their copies take a while (`BlockListView.insert(_:)`): the main actor goes on, they're told
/// to the app and can be stopped, and they land where the person is once copied, in the order they came.
extension EditorWindowTests {
    /// A file that takes a while to copy (one a cloud provider downloads first, a large one on a slow volume) copies
    /// off the main actor, which goes on meanwhile, telling the app how far it's got; it goes in once copied, and images
    /// brought in after it wait their turn, so they go in in the order they came.
    @Test
    func imagesCopyWhileTheViewGoesOn() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let png = try Self.png(width: 4, height: 4)
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try png.write(to: slow)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        var started: [ImageImportProgress] = []
        editing.controller.onImportingImages = { started.append($0) }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 7)
        let first = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        // The main actor runs while the copy waits: copying there, it would wait until the hold gives up.
        #expect(hold.state.gaveUp == 0)
        #expect(started.count == 1 && started.first?.isFinished == false)
        #expect(editing.markdown == "Before after.\n")
        // Beside the document already, it needs no copy: only waiting its turn keeps it after the first.
        let near = folder.url.appendingPathComponent("near.png")
        try png.write(to: near)
        let second = try #require(editing.list.insert([.file(near)]))
        hold.letGo()
        let wentIn = (await first.value, await second.value)
        #expect(wentIn == (true, true))
        #expect(started.count == 2 && started.allSatisfy(\.isFinished))
        #expect(started.first?.fraction == 1)
        #expect(editing.markdown == "Before ![slow](assets/slow.png)![near](near.png)after.\n")
    }

    /// Cancelled while its copy waits on the file, an import stops at once, leaving no copy and no `assets` folder, and
    /// puts nothing in.
    @Test
    func aCancelledImportLeavesNothing() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        var started: [ImageImportProgress] = []
        editing.controller.onImportingImages = { started.append($0) }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 7)
        let task = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        started.first?.cancel()
        #expect(await task.value == false)
        // Stopped while the hold still waited, rather than once it gave up.
        #expect(hold.state.gaveUp == 0)
        #expect(started.first?.isFinished == true)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("assets").path))
        #expect(editing.markdown == "Before after.\n")
    }

    /// Images still waiting their turn when the view comes to show another file never come in, and nothing is copied
    /// for them.
    @Test
    func importsWaitingForAFileNoLongerShownStop() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let png = try Self.png(width: 4, height: 4)
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        let waiting = elsewhere.url.appendingPathComponent("waiting.png")
        try png.write(to: slow)
        try png.write(to: waiting)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        var started: [ImageImportProgress] = []
        editing.controller.onImportingImages = { started.append($0) }
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 7)
        let first = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        let second = try #require(editing.list.insert([.file(waiting)]))
        let other = EditorController()
        other.attach(editing.list)
        editing.list.setDocument(MarkdownParser.parse(SourceBuffer("Other file.\n")), keepingPlace: false)
        hold.letGo()
        let wentIn = (await first.value, await second.value)
        #expect(wentIn == (false, false))
        // Nothing of the second was copied.
        #expect(started.count == 2 && started.allSatisfy(\.isFinished) && started[1].fraction == 0)
        #expect(editing.markdown == "Other file.\n")
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("assets").path))
    }

    /// Images replace the selection they were brought in over, as a paste does; but a selection made while they copy is
    /// the person's, which they go after rather than replace.
    @Test
    func aSelectionMadeWhileImagesCopyIsKept() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let editing = Editing("Before after.\n")
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 7)
        editing.focused?.setSelectedRange(NSRange(location: 7, length: 5))
        let over = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        hold.letGo()
        #expect(await over.value)
        #expect(editing.markdown == "Before ![slow](assets/slow.png).\n")

        editing.place(0, 0)
        let after = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 2 }
        editing.focused?.setSelectedRange(NSRange(location: 0, length: 6))
        hold.letGo()
        #expect(await after.value)
        #expect(editing.markdown == "Before![slow](assets/slow-2.png) ![slow](assets/slow.png).\n")
    }

    /// Images go where the caret is once they're copied, checked there: a selection made meanwhile that ends in code
    /// takes none, as code would read their Markdown as code. With the keyboard moved on (the find bar, the sidebar),
    /// they go at the caret the block kept, leaving the keyboard where it went; and with Esc selecting the block whole,
    /// at its caret, not after the block.
    @Test
    func imagesLandingCheckWhereTheyGo() async throws {
        let folder = try TemporaryFolder()
        defer { folder.cleanUp() }
        let elsewhere = try TemporaryFolder()
        defer { elsewhere.cleanUp() }
        let slow = elsewhere.url.appendingPathComponent("slow.png")
        try Self.png(width: 4, height: 4).write(to: slow)
        let source = "Before after.\n\n```\ncode\n```\n"
        let editing = Editing(source)
        defer { editing.close() }
        editing.list.setImageSource(directory: folder.url, allowsRemote: false)
        let hold = HeldReads(of: slow)
        defer { hold.stop() }

        editing.place(0, 7)
        let intoCode = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 1 }
        editing.list.select(anchor: DocumentPosition(index: 0, offset: 2), focus: DocumentPosition(index: 1, offset: 2))
        hold.letGo()
        #expect(await intoCode.value == false)
        #expect(editing.markdown == source)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appendingPathComponent("assets").path))

        editing.place(0, 7)
        let keyboardElsewhere = try #require(editing.list.insert([.file(slow)]))
        // Beside the document, waiting its turn: it lands after the first, the keyboard still elsewhere.
        let near = folder.url.appendingPathComponent("near.png")
        try Self.png(width: 4, height: 4).write(to: near)
        let next = try #require(editing.list.insert([.file(near)]))
        try await waitUntil { hold.state.holding == 2 }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        editing.window.contentView?.addSubview(field)
        defer { field.removeFromSuperview() }
        editing.window.makeFirstResponder(field)
        hold.letGo()
        let landed = (await keyboardElsewhere.value, await next.value)
        #expect(landed == (true, true))
        #expect(editing.markdown == "Before ![slow](assets/slow.png)![near](near.png)after.\n\n```\ncode\n```\n")
        #expect((editing.window.firstResponder as? NSText)?.delegate === field)
        // The caret the block keeps is after them, where the keyboard comes back to.
        #expect(editing.list.lastSelectedRange()?.start == DocumentPosition(index: 0, offset: 9))

        editing.place(0, 7)
        let afterEscape = try #require(editing.list.insert([.file(slow)]))
        try await waitUntil { hold.state.holding == 3 }
        editing.list.escape(in: try #require(editing.focused))
        #expect(editing.list.blockSelection != nil)
        hold.letGo()
        #expect(await afterEscape.value)
        #expect(editing.markdown == "Before ![slow](assets/slow-2.png)![slow](assets/slow.png)![near](near.png)after.\n\n```\ncode\n```\n")
    }
}

/// Holds coordinated reads of a file, as a cloud provider downloading it does, until the test lets them go, or for at
/// most 5 seconds, so a read made on the main actor ends the wait rather than the test.
private nonisolated final class HeldReads: NSObject, NSFilePresenter, @unchecked Sendable {
    let presentedItemURL: URL?
    let presentedItemOperationQueue = OperationQueue()
    let state: HoldState
    private let release = DispatchSemaphore(value: 0)

    @MainActor
    init(of file: URL) {
        presentedItemURL = file
        state = HoldState()
        super.init()
        NSFileCoordinator.addFilePresenter(self)
    }

    func relinquishPresentedItem(toReader reader: @escaping @Sendable ((@Sendable () -> Void)?) -> Void) {
        let state = state
        Task { @MainActor in
            state.holding += 1
        }
        if release.wait(timeout: .now() + 5) == .timedOut {
            Task { @MainActor in
                state.gaveUp += 1
            }
        }
        reader(nil)
    }

    func letGo() {
        release.signal()
    }

    func stop() {
        NSFileCoordinator.removeFilePresenter(self)
        release.signal()
    }
}

/// Reads `HeldReads` held, and gave up holding, observably, for `waitUntil`.
@MainActor
@Observable
private final class HoldState {
    var holding = 0
    var gaveUp = 0
}
