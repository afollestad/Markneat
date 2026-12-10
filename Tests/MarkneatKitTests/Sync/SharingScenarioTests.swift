import Foundation
import Testing

@testable import MarkneatKit

@MainActor
struct SharingScenarioTests {
    @Test(arguments: SharingScenario.catalog)
    func scenario(_ scenario: SharingScenario) async throws {
        try await scenario.run()
    }
}

extension SharingScenario {
    static let ownerMacs = [Mac(name: "Mac A", account: "owner"), Mac(name: "Mac B", account: "owner")]

    static let catalog: [SharingScenario] = [
        SharingScenario(name: "The owner's Macs edit a shared note at once", macs: ownerMacs, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "Both edit", action: { world in
                try world.mac("Mac A").write("# Plan A\n", "Plan.md")
                try world.mac("Mac B").write("# Plan B\n", "Plan.md")
            }, expect: { world in
                #expect(world.owner.files(in: .notes).keys.filter { $0.hasPrefix("Plan") }.count == 2, "One kept beside the other")
                try expectShared("Plan.md", in: world)
            })
        ]),
        SharingScenario(name: "The Welcome note is shared and edited", macs: ownerMacs, steps: [
            .share("Welcome.md"),
            .write("# Hello\n", "Welcome.md", on: "Mac B"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectShared("Welcome.md", in: world)
                let text = try world.mac("Mac A").read("Welcome.md")
                #expect(text == "# Hello\n")
            })
        ]),
        SharingScenario(name: "Unsaved edits hold a shared note's new version", macs: ownerMacs, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "B has unsaved edits while A edits", action: { world in
                let macB = try world.mac("Mac B")
                macB.host.unsaved.insert(macB.folder().appendingPathComponent("Plan.md").standardizedFileURL.path)
                try world.mac("Mac A").write("# Plan A\n", "Plan.md")
            }, expect: { world in
                let text = try world.mac("Mac B").read("Plan.md")
                #expect(text == "# Plan\n")
            }),
            Step(name: "B's edits are dropped", action: { world in
                try world.mac("Mac B").host.unsaved = []
            }, expect: { world in
                let text = try world.mac("Mac B").read("Plan.md")
                #expect(text == "# Plan A\n")
                try expectShared("Plan.md", in: world)
            })
        ]),
        SharingScenario(name: "The owner renames a shared note", macs: ownerMacs, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "Rename", action: { world in
                try world.mac("Mac B").move("Plan.md", to: "Trip.md")
            }, expect: { world in
                try expectShared("Trip.md", in: world)
                let text = try world.mac("Mac A").read("Trip.md")
                #expect(text == "# Plan\n")
            })
        ]),
        SharingScenario(name: "A shared note's image stays in its share as it changes", macs: ownerMacs, steps: [
            .write("![Map](Media/map.png)\n", "Trip/Plan.md", on: "Mac A"),
            .write("map", "Trip/Media/map.png", on: "Mac A"),
            .share("Trip/Plan.md"),
            .write("new map", "Trip/Media/map.png", on: "Mac B"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectParent(of: "Trip/Media/map.png", is: "Trip/Plan.md", in: world)
                let text = try world.mac("Mac A").read("Trip/Media/map.png")
                #expect(text == "new map")
            })
        ]),
        SharingScenario(name: "An image added to a shared note joins its share", macs: ownerMacs, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "B adds an image", action: { world in
                let macB = try world.mac("Mac B")
                try macB.write("map", "map.png")
                try macB.write("# Plan\n\n<img src=\"map.png\">\n", "Plan.md")
            }, expect: { world in
                try expectParent(of: "map.png", is: "Plan.md", in: world)
            }),
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .write("new map", "map.png", on: "Mac A"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectParent(of: "map.png", is: "Plan.md", in: world, "Membership only grows")
            })
        ]),
        SharingScenario(name: "An image above a shared note's folder stays out of its share", macs: ownerMacs, steps: [
            .write("map", "map.png", on: "Mac A"),
            .write("![Map](../map.png)\n", "Trip/Plan.md", on: "Mac A"),
            .share("Trip/Plan.md"),
            Step(name: "Check", action: { _ in }, expect: { world in
                #expect(world.owner.fileID("map.png").flatMap { world.owner.record($0)?.parent } == nil)
            })
        ]),
        SharingScenario(name: "An image another shared note holds stays in that one's share", macs: ownerMacs, steps: [
            .write("map", "map.png", on: "Mac A"),
            .write("![Map](map.png)\n", "Plan.md", on: "Mac A"),
            .write("![Map](map.png)\n", "Trip.md", on: "Mac A"),
            .share("Plan.md"),
            .share("Trip.md"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectParent(of: "map.png", is: "Plan.md", in: world)
            })
        ]),
        SharingScenario(name: "A shared note too large to travel inline", macs: ownerMacs, steps: [
            .write(String(repeating: "a", count: SyncFileReader.inlineLimit + 1), "Big.md", on: "Mac A"),
            .share("Big.md"),
            .write(String(repeating: "b", count: SyncFileReader.inlineLimit + 1), "Big.md", on: "Mac B"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectShared("Big.md", in: world)
            })
        ]),
        SharingScenario(name: "The owner stops sharing", macs: ownerMacs, steps: [
            .write("![Map](map.png)\n", "Plan.md", on: "Mac A"),
            .write("map", "map.png", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "Stop", action: { world in
                let root = try #require(world.owner.fileID("Plan.md"))
                try world.owner.stopSharing(#require(world.owner.record(root)?.shareName))
            }),
            .write("# Plan\n", "Plan.md", on: "Mac B"),
            .write("new map", "map.png", on: "Mac B"),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectParent(of: "map.png", is: "Plan.md", in: world, "Parents stay")
            })
        ])
    ]

    /// The note at `path` is the record that was shared, not one made again in its place.
    @MainActor
    static func expectShared(_ path: String, in world: SharingWorld) throws {
        let root = try #require(world.owner.fileID(path))
        #expect(world.owner.record(root)?.shareName != nil)
    }

    @MainActor
    static func expectParent(of path: String, is note: String, in world: SharingWorld, _ comment: Comment? = nil) throws {
        let root = try #require(world.owner.fileID(note))
        let parent = world.owner.fileID(path).flatMap { world.owner.record($0)?.parent }
        #expect(parent == root.name, comment)
    }
}

extension SharingScenario.Step {
    static func write(_ text: String, _ path: String, on mac: String) -> Self {
        Self(name: "\(mac) writes \(path)") { world in
            try world.mac(mac).write(text, path)
        }
    }

    /// The owner shares the note at `path` with `participant`, who accepts.
    static func share(_ path: String) -> Self {
        Self(name: "Share \(path)") { world in
            let root = try #require(world.owner.fileID(path))
            let share = try #require(world.owner.share(root))
            world.owner.invite("participant", to: share)
            world.owner.accept(share, by: "participant")
        }
    }
}
