@testable import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import Synchronization
import Testing
import UIKit

@testable import MarkneatMobile

extension SnapshotTests {
    enum GateCover: CaseIterable {
        case alert, workspaceAlert, sheet, alertOverSheet
    }

    @Test(arguments: GateCover.allCases)
    func aGateAsksForFaceIDOnceWhatsOverItCloses(_ cover: GateCover) async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let gate = try await GatedNote(self, in: profile)
        defer { gate.window.isHidden = true }
        let hasSheet = cover == .sheet || cover == .alertOverSheet
        if hasSheet {
            gate.model.sheet = .newICloudWorkspace
            try await gate.covered(by: 1)
        }
        if cover == .workspaceAlert {
            gate.model.error = WorkspaceError("Alert", message: "")
            try await gate.covered(by: 1)
        } else if cover != .sheet {
            try await gate.showAlert()
        }
        try await gate.leave()
        try await gate.returned()
        #expect(gate.asks == 0)

        if cover == .alertOverSheet {
            gate.closeAlert()
            try await gate.covered(by: 1)
            #expect(gate.asks == 0)
        }
        if hasSheet {
            gate.model.sheet = nil
        } else if cover == .workspaceAlert {
            gate.model.error = nil
        } else {
            gate.closeAlert()
        }
        try await poll { gate.model.showsUnlockedNote }
        #expect(gate.asks == 1)
        await gate.model.deactivate()
    }

    @Test func aGateWhoseFaceIDWasCancelledStaysQuietAsAnAlertCloses() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let gate = try await GatedNote(self, in: profile)
        defer { gate.window.isHidden = true }
        gate.keychain.refuses = true
        try await gate.leave()
        try await poll { gate.asks == 1 }

        try await gate.showAlert()
        gate.scene.phase = .inactive
        await gate.settle()
        gate.scene.phase = .active
        await gate.settle()
        gate.closeAlert()
        try await gate.covered(by: 0)
        #expect(gate.asks == 1)
        await gate.model.deactivate()
    }

    /// Face ID is refused throughout, or asking too soon would open the note and leave the count right.
    @Test func aGateLockedInSightStaysQuietAsAnAlertClosesUntilThePersonLeaves() async throws {
        let profile = AppStorageProfile.test()
        defer { profile.cleanUp() }
        let gate = try await GatedNote(self, in: profile)
        defer { gate.window.isHidden = true }
        gate.keychain.refuses = true
        try await gate.showAlert()
        await gate.model.services.notes.relock()
        try await gate.returned()
        gate.closeAlert()
        try await gate.covered(by: 0)
        #expect(gate.asks == 0)

        try await gate.leave()
        try await poll { gate.asks > 0 }
        await gate.settle()
        #expect(gate.asks == 1)
        await gate.model.deactivate()
    }
}

/// A window showing a locked note, unlocked, on a device with Face ID.
@MainActor
private struct GatedNote {
    let model: WorkspaceWindowModel
    let window: UIWindow
    let keychain: MemoryNoteKeychain
    let scene = ScenePhaseHolder()
    private let tests: SnapshotTests
    private let system: MobileSystem
    private let count = AskCount()

    /// How often Face ID came up.
    var asks: Int {
        count.value.withLock { $0 }
    }

    init(_ tests: SnapshotTests, in profile: AppStorageProfile) async throws {
        self.tests = tests
        system = MobileSystem { .faceID }
        model = try await tests.openLockedNote(in: profile, system: system)
        keychain = try #require(model.services.notes.keychain as? MemoryNoteKeychain)
        keychain.whileConfirming = { [count] in count.value.withLock { $0 += 1 } }
        window = try tests.shownWindow()
        window.rootViewController = UIHostingController(rootView: PhasedScreen(model: model, scene: scene))
        try await tests.poll { [model, window] in model.hostWindow === window }
    }

    func showAlert() async throws {
        let alert = UIAlertController(title: "Alert", message: nil, preferredStyle: .alert)
        MobileSystem.topController(in: window)?.present(alert, animated: false)
        try await tests.poll { MobileSystem.topController(in: window) === alert }
        await settle()
    }

    func closeAlert() {
        MobileSystem.topController(in: window)?.dismiss(animated: false)
    }

    /// Waits until `count` sheets and alerts are up, and settled.
    func covered(by count: Int) async throws {
        try await tests.poll {
            sequence(first: window.rootViewController) { $0?.presentedViewController }.prefix { $0 != nil }.count == count + 1
        }
        await settle()
    }

    /// Locks the note as the person leaves, and comes back.
    func leave() async throws {
        let notes = model.services.notes
        notes.isLeft = true
        await notes.relock()
        notes.isLeft = false
    }

    /// Waits for the gate to show, and settle.
    func returned() async throws {
        try await tests.poll { window.first(UITextField.self) { $0.isSecureTextEntry } != nil }
        await settle()
    }

    /// Lets what a change sets off run as far as it goes by itself.
    func settle() async {
        await MobileSystem.transitionsEnd(in: window)
        for _ in 0..<3 {
            await system.nextCommit(in: window)
        }
    }
}

private final class AskCount: Sendable {
    let value = Mutex(0)
}

@Observable
private final class ScenePhaseHolder {
    var phase = ScenePhase.active
}

/// The workspace in a scene whose phase the test sets.
private struct PhasedScreen: View {
    let model: WorkspaceWindowModel
    let scene: ScenePhaseHolder

    var body: some View {
        WorkspaceScreen(model: model)
            .environment(\.scenePhase, scene.phase)
    }
}
