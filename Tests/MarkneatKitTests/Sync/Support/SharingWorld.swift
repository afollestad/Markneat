import Foundation
import Testing

@testable import MarkneatKit

/// The accounts and Macs one sharing scenario runs on, and what its steps so far say should have happened.
@MainActor
final class SharingWorld {
    let server = SyncTestServer()
    private(set) var macs: [SyncTestMac] = []
    /// What each Mac's steps moved to its Trash, by Mac and item name.
    var expectedTrash: [String: [String]] = [:]
    /// The workspaces each Mac's steps hold back for a newer version.
    var expectedDeferrals: [String: Set<WorkspaceID>] = [:]
    /// Shared databases a test reaches apart from its Macs'.
    private var addedTransports: [SyncTestSharedTransport] = []
    /// The shared databases the Macs reached, across restarts too, whose attempts the invariants judge.
    var sharedTransports: [SyncTestSharedTransport] {
        macs.flatMap { $0.earlierSharedTransports + ($0.sharedTransport.map { [$0] } ?? []) } + addedTransports
    }

    /// Starts a Mac signed in to `account`, `configuring` it first.
    @discardableResult
    func addMac(_ name: String, account: String, personName: String? = nil, configuring: (SyncTestMac) -> Void = { _ in }) async -> SyncTestMac {
        let mac = SyncTestMac(cloud: server.cloud(for: account), name: name, server: server, personName: personName)
        configuring(mac)
        macs.append(mac)
        await mac.start()
        return mac
    }

    func add(_ transport: SyncTestSharedTransport) {
        addedTransports.append(transport)
    }

    func mac(_ name: String) throws -> SyncTestMac {
        try #require(macs.first { $0.name == name })
    }

    /// The account every scenario shares from.
    var owner: SyncTestCloud {
        server.cloud(for: "owner")
    }

    /// Syncs every Mac in turn until two rounds in a row change nothing on the server and try no save there that it
    /// refuses: each has fetched all there is, then compared its folders once more, sending what that fetch left it to
    /// send, as a note's share's media. `false` when that takes more than `rounds`.
    func settle(rounds: Int = 10) async -> Bool {
        var quiet = 0
        for _ in 0..<rounds {
            let before = activity
            for mac in macs {
                await mac.sync()
            }
            quiet = activity == before ? quiet + 1 : 0
            if quiet == 2 {
                return true
            }
        }
        return false
    }

    /// What the server did, and what participants tried there.
    private var activity: [Int] {
        [server.timeline.sequence] + sharedTransports.map(\.saves)
    }

    func cleanUp() {
        for mac in macs {
            mac.cleanUp()
        }
    }
}

/// A scenario as steps, each run, settled (`SharingWorld.settle`), then checked against `SharingInvariants` and its
/// own expectations.
struct SharingScenario: Sendable, CustomTestStringConvertible {
    struct Mac: Sendable {
        let name: String
        let account: String
    }

    struct Step: Sendable {
        let name: String
        let action: @MainActor @Sendable (SharingWorld) async throws -> Void
        var expect: @MainActor @Sendable (SharingWorld) throws -> Void = { _ in }
    }

    let name: String
    let macs: [Mac]
    let steps: [Step]

    var testDescription: String {
        name
    }

    @MainActor
    func run() async throws {
        let world = SharingWorld()
        defer { world.cleanUp() }
        for mac in macs {
            await world.addMac(mac.name, account: mac.account)
        }
        let started = await world.settle()
        #expect(started, "Sync never settled")
        for step in steps {
            try await step.action(world)
            let settled = await world.settle()
            #expect(settled, "\(step.name): sync never settled")
            let violations = SharingInvariants.check(world)
            #expect(violations.isEmpty, "\(step.name): \(violations)")
            try step.expect(world)
        }
    }
}
