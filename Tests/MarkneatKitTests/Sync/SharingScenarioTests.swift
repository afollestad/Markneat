import Foundation
import Testing

@testable import MarkneatKit

@MainActor
@Suite(.serialized)
struct SharingScenarioTests {
    @Test(arguments: SharingScenario.catalog)
    func scenario(_ scenario: SharingScenario) async throws {
        try await scenario.run()
    }
}

extension SharingScenario {
    static let ownerMacs = [Mac(name: "Mac A", account: "owner"), Mac(name: "Mac B", account: "owner")]
    static let withParticipant = ownerMacs + [Mac(name: "Mac P", account: "participant")]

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
        ]),
        SharingScenario(name: "The owner deletes a shared note in Finder, keeps sharing, then stops", macs: ownerMacs, steps: [
            .write("![Map](map.png)\n", "Plan.md", on: "Mac A"),
            .write("map", "map.png", on: "Mac A"),
            .share("Plan.md"),
            .delete("Plan.md", on: "Mac B", stopSharing: false),
            Step(name: "Check", action: { _ in }, expect: { world in
                try expectShared("Plan.md", in: world)
                let text = try world.mac("Mac B").read("Plan.md")
                #expect(text == "![Map](map.png)\n")
            }),
            .delete("Plan.md", on: "Mac A", stopSharing: true),
            Step(name: "Check", action: { _ in }, expect: { world in
                #expect(world.owner.fileID("Plan.md") == nil)
                #expect(world.owner.shares.isEmpty)
            })
        ]),
        SharingScenario(name: "A participant who may only read follows a note and its image", macs: withParticipant, steps: [
            .write("![Map](Media/map.png)\n", "Trip/Plan.md", on: "Mac A"),
            .write("map", "Trip/Media/map.png", on: "Mac A"),
            .share("Trip/Plan.md", permission: .readOnly),
            Step(name: "Check", action: { _ in }, expect: { world in
                let macP = try world.mac("Mac P")
                #expect(macP.claimedPaths() == ["Plan.md", "Media/map.png"])
                #expect(macP.read("Media/map.png") == "map")
            }),
            .write("![Map](Media/map.png) and more\n", "Trip/Plan.md", on: "Mac B"),
            .write("new map", "Trip/Media/map.png", on: "Mac A"),
            Step(name: "Check", action: { _ in }, expect: { world in
                let macP = try world.mac("Mac P")
                #expect(macP.read("Plan.md") == "![Map](Media/map.png) and more\n")
                #expect(macP.read("Media/map.png") == "new map")
            })
        ]),
        SharingScenario(name: "A participant edits and renames a shared note", macs: withParticipant, steps: [
            .write("One\nTwo\n", "Trip/Plan.md", on: "Mac A"),
            .share("Trip/Plan.md"),
            .write("One P\nTwo\n", "Plan.md", on: "Mac P"),
            Step(name: "Edits at once", action: { world in
                try world.mac("Mac B").write("One P\nTwo B\n", "Trip/Plan.md")
                try world.mac("Mac P").write("Zero\nOne P\nTwo\n", "Plan.md")
            }, expect: { world in
                let text = try world.mac("Mac A").read("Trip/Plan.md")
                #expect(text == "Zero\nOne P\nTwo B\n")
            }),
            Step(name: "P renames it", action: { world in
                try world.mac("Mac P").move("Plan.md", to: "Roadmap.md")
            }, expect: { world in
                try expectShared("Trip/Roadmap.md", in: world)
                let text = try world.mac("Mac B").read("Trip/Roadmap.md")
                #expect(text == "Zero\nOne P\nTwo B\n")
            })
        ]),
        SharingScenario(name: "A participant pastes an image into a shared note", macs: withParticipant, steps: [
            .write("# Plan\n", "Trip/Plan.md", on: "Mac A"),
            .share("Trip/Plan.md"),
            Step(name: "P pastes an image", action: { world in
                let macP = try world.mac("Mac P")
                let claim = try #require(macP.sync.assetClaim(for: macP.folder().appendingPathComponent("Plan.md")))
                let source = try AssetImporter.importData(Data("png".utf8), named: "", pathExtension: "png", into: macP.folder(), claim: claim).source
                try macP.write("# Plan\n\n![](\(source))\n", "Plan.md")
            }, expect: { world in
                let macB = try world.mac("Mac B")
                let image = try #require(macB.files().keys.first { $0.hasPrefix("Trip/assets/image-") })
                #expect(macB.read(image) == "png")
                try expectParent(of: image, is: "Trip/Plan.md", in: world)
            })
        ]),
        SharingScenario(name: "A participant's edit after the share became view only", macs: withParticipant, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "View only, then P edits", action: { world in
                let root = try #require(world.owner.fileID("Plan.md"))
                try world.owner.setPermission(.readOnly, of: "participant", in: #require(world.owner.record(root)?.shareName))
                try world.mac("Mac P").write("# Mine\n", "Plan.md")
            }, expect: { world in
                let macP = try world.mac("Mac P")
                #expect(macP.read("Plan.md") == "# Plan\n")
                #expect(macP.read("Plan (Your Changes).md") == "# Mine\n")
            })
        ]),
        SharingScenario(name: "A participant who joined by link loses the note as the link goes off", macs: withParticipant, steps: [
            .write("![Map](Media/map.png)\n", "Trip/Plan.md", on: "Mac A"),
            .write("map", "Trip/Media/map.png", on: "Mac A"),
            Step(name: "P joins by link") { world in
                let root = try #require(world.owner.fileID("Trip/Plan.md"))
                let share = try #require(await world.mac("Mac A").share(root))
                world.owner.setLink(.readWrite, of: share)
                world.owner.acceptByLink(share, by: "participant")
            },
            Step(name: "The link goes off", action: { world in
                let root = try #require(world.owner.fileID("Trip/Plan.md"))
                try world.owner.setLink(nil, of: #require(world.owner.record(root)?.shareName))
                world.expectedTrash["Mac P", default: []] += ["Plan.md", "map.png"]
            }, expect: { world in
                let macP = try world.mac("Mac P")
                #expect(macP.files().keys.sorted() == ["Welcome.md"])
                #expect(macP.folders().isEmpty)
                #expect(macP.sync.issues.count == 1)
            })
        ]),
        SharingScenario(name: "A participant leaves a shared note", macs: withParticipant, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            .share("Plan.md"),
            Step(name: "P leaves", action: { world in
                let macP = try world.mac("Mac P")
                #expect(macP.sync.leaveSharedNote(at: macP.folder().appendingPathComponent("Plan.md")))
                world.expectedTrash["Mac P", default: []].append("Plan.md")
            }, expect: { world in
                let root = try #require(world.owner.fileID("Plan.md"))
                let share = try #require(world.owner.record(root)?.shareName)
                #expect(world.owner.shares[share]?.participants["participant"]?.state == .left)
                let text = try world.mac("Mac P").read("Plan.md")
                #expect(text == nil)
            })
        ]),
        SharingScenario(name: "The owner moves a shared note to another workspace", macs: ownerMacs, steps: [
            .write("# Plan\n", "Plan.md", on: "Mac A"),
            Step(name: "A makes Work") { world in
                _ = try world.mac("Mac A").registry.create(named: "Work")
            },
            .share("Plan.md"),
            Step(name: "A moves it to Work and stops sharing", action: { world in
                let macA = try world.mac("Mac A")
                let work = try #require(macA.registry.workspaces.first { $0.name == "Work" })
                try FileManager.default.moveItem(
                    at: macA.folder().appendingPathComponent("Plan.md"), to: macA.folder(work.id).appendingPathComponent("Plan.md")
                )
                try await answer(on: macA, stopSharing: true, in: world)
                world.expectedTrash["Mac B", default: []].append("Plan.md")
            }, expect: { world in
                let work = try #require(world.mac("Mac B").registry.workspaces.first { $0.name == "Work" })
                #expect(world.owner.fileID("Plan.md") == nil)
                let moved = try #require(world.owner.fileID("Plan.md", in: work.id))
                #expect(world.owner.record(moved)?.shareName == nil)
                let text = try world.mac("Mac B").read("Plan.md", in: work.id)
                #expect(text == "# Plan\n")
            })
        ])
    ]

    /// Lets sync find the deletion `mac` made, then answers its question.
    @MainActor
    static func answer(on mac: SyncTestMac, stopSharing: Bool, in world: SharingWorld) async throws {
        _ = await world.settle()
        let question = try #require(mac.sync.stopSharingQuestions.first)
        await mac.sync.answer(question, stopSharing: stopSharing)
    }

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

    /// `mac` deletes the shared note at `path` as Finder would, and answers whether that stops its share.
    static func delete(_ path: String, on mac: String, stopSharing: Bool) -> Self {
        Self(name: "\(mac) deletes \(path)") { world in
            let deleting = try world.mac(mac)
            try FileManager.default.removeItem(at: deleting.folder().appendingPathComponent(path))
            try await SharingScenario.answer(on: deleting, stopSharing: stopSharing, in: world)
            for other in world.macs where other !== deleting && stopSharing {
                world.expectedTrash[other.name, default: []].append((path as NSString).lastPathComponent)
            }
        }
    }

    /// The owner shares the note at `path` with `participant`, who accepts.
    static func share(_ path: String, permission: SyncTestCloud.Permission = .readWrite) -> Self {
        Self(name: "Share \(path)") { world in
            let root = try #require(world.owner.fileID(path))
            let share = try #require(await world.mac("Mac A").share(root))
            world.owner.invite("participant", to: share, permission: permission)
            world.owner.accept(share, by: "participant")
        }
    }
}
