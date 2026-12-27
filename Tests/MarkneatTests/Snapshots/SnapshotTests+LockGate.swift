import AppKit
@testable import MarkneatAppCore
import MarkneatTestSupport
@testable import MarkneatUI
import SwiftUI
import Testing

@testable import Markneat

extension SnapshotTests {
    @Test
    @MainActor
    func aGateAsksForTouchIDOnceTheAlertsOverItClose() async throws {
        let gate = try await GatedPane()
        defer { gate.close() }
        let alerts = [gate.showAlert(), gate.showAlert()]
        gate.notes.isLeft = true
        await gate.notes.relock()
        gate.notes.isLeft = false
        try await gate.shows()
        for alert in alerts {
            #expect(gate.host.attachedSheet === alert.window)
            #expect(gate.asks == 0)
            await gate.closeAlert(alert)
        }
        try await waitUntil { gate.notes.isUnlocked }
        #expect(gate.asks == 1)
        await gate.window.deactivate()
    }

    @Test
    @MainActor
    func aGateAsksForTouchIDOnceEveryErrorsAlertCloses() async throws {
        let gate = try await GatedPane()
        defer { gate.close() }
        let titles = ["One", "Two", "Three"]
        titles.forEach { gate.window.show(WorkspaceError($0, message: "")) }
        try await gate.poll { gate.host.attachedSheet != nil }
        gate.notes.isLeft = true
        await gate.notes.relock()
        gate.notes.isLeft = false
        try await gate.shows()
        for title in titles {
            try await gate.poll { gate.host.attachedSheet != nil && gate.window.error?.title == title }
            await gate.settle()
            #expect(gate.asks == 0)
            let alert = try #require(gate.host.attachedSheet?.contentView)
            try #require(HostedWorkspace.find(NSButton.self, in: alert)).performClick(nil)
            try await waitUntil { gate.window.error?.title != title }
        }
        try await waitUntil { gate.notes.isUnlocked }
        #expect(gate.asks == 1)
        await gate.window.deactivate()
    }

    /// Touch ID is refused throughout, or asking too soon would open the note and leave the count right.
    @Test
    @MainActor
    func aGateLockedInSightStaysQuietAsAnAlertClosesUntilThePersonLeaves() async throws {
        let gate = try await GatedPane()
        defer { gate.close() }
        gate.keychain.refuses = true
        var alert = gate.showAlert()
        await gate.notes.relock()
        try await gate.shows()
        await gate.closeAlert(alert)
        #expect(gate.asks == 0)

        alert = gate.showAlert()
        await gate.settle()
        await gate.closeAlert(alert)
        #expect(gate.asks == 0)

        alert = gate.showAlert()
        await gate.settle()
        await gate.setMain(false)
        await gate.setMain(true)
        #expect(gate.asks == 0)
        await gate.closeAlert(alert)
        try await waitUntil { gate.asks > 0 }
        await gate.settle()
        #expect(gate.asks == 1)
        await gate.window.deactivate()
    }
}

/// A locked note, unlocked, in the main window of a Mac with Touch ID.
@MainActor
private struct GatedPane {
    let window: WorkspaceWindowModel
    let host = StandInMainWindow(
        contentRect: CGRect(x: -3000, y: -3000, width: 600, height: 500),
        styleMask: [.titled],
        backing: .buffered,
        defer: false
    )
    let keychain: MemoryNoteKeychain
    private let pane: HostedPane
    private let note: URL
    private let active = ActiveState()
    private let count = AskCount()

    var notes: NotesLockService {
        pane.app.services.notes
    }

    /// How often Touch ID came up.
    var asks: Int {
        count.value
    }

    init() async throws {
        pane = try await SnapshotTests.hostDocumentPane(markdown: "Text\n")
        window = pane.window
        note = try #require(window.document?.session?.url)
        keychain = try #require(pane.app.services.notes.keychain as? MemoryNoteKeychain)
        keychain.whileConfirming = { @MainActor [count] in count.value += 1 }
        pane.host.contentView = nil
        host.isReleasedWhenClosed = false
        host.isMain = true
        window.attach(host)
        try await notes.setPassword("one", hint: nil)
        try await notes.lock(note, in: note.deletingLastPathComponent())
        host.contentView = NSHostingView(rootView: ActivePane(model: window, active: active))
    }

    func close() {
        host.close()
        pane.close()
    }

    func showAlert() -> NSAlert {
        let alert = NSAlert()
        alert.beginSheetModal(for: host) { _ in }
        active.state = .inactive
        return alert
    }

    /// For what's not observable, as `waitUntil` needs: a window's sheet.
    func poll(_ met: () -> Bool) async throws {
        let start = ContinuousClock.now
        while !met() {
            try #require(ContinuousClock.now - start < .seconds(30))
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The window has the keyboard back before its sheet has ended, as in the app.
    func closeAlert(_ alert: NSAlert) async {
        active.state = .key
        await settle()
        host.endSheet(alert.window)
        active.state = host.attachedSheet == nil ? .key : .inactive
        await settle()
    }

    func setMain(_ isMain: Bool) async {
        host.isMain = isMain
        NotificationCenter.default.post(name: isMain ? NSWindow.didBecomeMainNotification : NSWindow.didResignMainNotification, object: host)
        await settle()
    }

    /// Lets the gate show, and settle.
    func shows() async throws {
        await settle()
        _ = try #require(host.contentView.flatMap { HostedWorkspace.find(NSSecureTextField.self, in: $0) })
    }

    /// Lets what a change sets off run as far as it goes by itself, the gate's look at the note before it asks included.
    func settle() async {
        for _ in 0..<2 {
            _ = await SnapshotTests.settled(host) { _ in nil as Bool? }
            _ = await notes.deviceOpens(note)
        }
    }
}

@MainActor
@Observable
private final class AskCount {
    var value = 0
}

/// Stands in for the window's own `controlActiveState`: no test window gets the keyboard.
@Observable
private final class ActiveState {
    var state = ControlActiveState.key
}

private struct ActivePane: View {
    let model: WorkspaceWindowModel
    let active: ActiveState

    var body: some View {
        DocumentPane(model: model)
            .modifier(WorkspacePresentations(model: model))
            .environment(\.controlActiveState, active.state)
    }
}
