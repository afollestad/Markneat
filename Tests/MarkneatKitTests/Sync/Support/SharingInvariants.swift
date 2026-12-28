import Foundation

@testable import MarkneatKit

/// What must hold after every settled step of a sharing scenario; each violation is one line, led by the check's name.
@MainActor
enum SharingInvariants {
    static func check(_ world: SharingWorld) -> [String] {
        participantsReachOnlyNotes(world)
            + macsMatchTheServer(world)
            + sharedNotesMatchTheirOwners(world)
            + sharedFilesHaveTheirShare(world)
            + trashTracesToAStep(world)
            + participantsWriteOnlyNotes(world)
            + refusedEditsStayWithTheirAccount(world)
            + sharesHoldTheirMedia(world)
            + nothingIsHeldBackUnexpectedly(world)
            + accountsMacsAgreeOnPlacements(world)
    }

    /// Participants reach only files, each written at the shared schema version, and none names a Mac as its editor.
    static func participantsReachOnlyNotes(_ world: SharingWorld) -> [String] {
        let macNames = Set(world.macs.map(\.name))
        var violations: [String] = []
        for owner in world.server.clouds.values.sorted(by: { $0.ownerName < $1.ownerName }) {
            for account in owner.participants.sorted() {
                for (id, record) in owner.records(sharedWith: account).sorted(by: { $0.key < $1.key }) {
                    if record.type != .file {
                        violations.append("reach: \(account) reaches \(record.type) \(id)")
                    }
                    if record.schemaVersion < SyncPayloads.sharedSchemaVersion {
                        violations.append("reach: \(id) is written at version \(record.schemaVersion)")
                    }
                    if let editor = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.editedOn, macNames.contains(editor) {
                        violations.append("reach: \(id) names Mac \(editor) as its editor")
                    }
                }
            }
        }
        return violations
    }

    /// Once settled, each Mac's workspaces hold what its account's zones do, apart from files open with unsaved edits and
    /// the shared notes it holds for other accounts.
    static func macsMatchTheServer(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for mac in world.macs {
            let deferred = mac.sync.store?.state.deferred ?? []
            for zone in mac.cloud.zones.sorted(by: { $0.name < $1.name }) {
                guard let workspace = zone.workspace, mac.registry.workspace(workspace) != nil, !deferred.contains(workspace) else {
                    continue
                }
                let unsaved = { (path: String) in
                    mac.host.unsaved.contains(mac.folder(workspace).appendingPathComponent(path).standardizedFileURL.path)
                }
                let claimed = mac.claimedPaths(in: workspace)
                let waiting = pathsWaitingForAnUpdate(mac, in: zone)
                let here = mac.files(in: workspace).filter { !unsaved($0.key) && !claimed.contains($0.key) && !waiting.contains($0.key) }
                let there = mac.cloud.files(in: workspace).filter { !unsaved($0.key) && !waiting.contains($0.key) }
                for path in Set(here.keys).union(there.keys).sorted() where here[path] != there[path] {
                    violations.append("match: \(mac.name)'s \(path) in \(workspace.rawValue) differs from the server's")
                }
            }
        }
        return violations
    }

    /// Where files a newer Markneat changed are, here and on the server.
    private static func pathsWaitingForAnUpdate(_ mac: SyncTestMac, in zone: SyncZone) -> Set<String> {
        guard let store = mac.sync.store else {
            return []
        }
        return Set(store.newer(in: zone).keys.flatMap { id in
            [store.entry(id)?.path, mac.cloud.record(id).flatMap(WorkspaceSync.path(of:))].compactMap(\.self)
        })
    }

    /// Once settled, each Mac holds every file shared with its account as the owner's zone does, and none of them in its
    /// account's own zones.
    static func sharedNotesMatchTheirOwners(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for mac in world.macs {
            guard let shared = mac.sync.shared, let account = mac.cloud.account else {
                continue
            }
            for owner in world.server.clouds.values.sorted(by: { $0.ownerName < $1.ownerName }) where owner !== mac.cloud {
                for (id, record) in owner.records(sharedWith: account).sorted(by: { $0.key < $1.key }) {
                    guard case .workspace(let zone) = id.zone else {
                        continue
                    }
                    let sharedID = SyncRecordID(zone: .shared(owner: owner.ownerName, workspace: zone), name: id.name)
                    let workspace = shared.root(of: sharedID).flatMap(shared.placed)?.workspace
                    guard let entry = shared.store?.entry(sharedID), let workspace else {
                        violations.append("shared: \(mac.name) doesn't hold \(id)")
                        continue
                    }
                    let url = mac.folder(workspace).appendingPathComponent(entry.path)
                    if !mac.host.unsaved.contains(url.standardizedFileURL.path), (try? Data(contentsOf: url)) != record.content?.data() {
                        violations.append("shared: \(mac.name)'s \(entry.path) differs from \(id)")
                    }
                    if mac.cloud.fileID(entry.path, in: workspace) != nil {
                        violations.append("shared: \(mac.name) sent \(entry.path) as its account's own")
                    }
                }
            }
        }
        return violations
    }

    /// Once settled, each file a Mac holds for a share is one its account still reaches, but for one made here and never
    /// sent, or one whose note a whole fetch missed (`SharedNotesSync.isDetached`).
    static func sharedFilesHaveTheirShare(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for mac in world.macs {
            guard let shared = mac.sync.shared, let store = shared.store, let account = mac.cloud.account else {
                continue
            }
            for zone in store.syncedZones.sorted(by: { $0.storageKey < $1.storageKey }) {
                guard case .shared(let ownerName, let workspace) = zone else {
                    continue
                }
                let reached = world.server.cloud(owner: ownerName)?.records(sharedWith: account) ?? [:]
                for id in store.entries(in: zone).keys.sorted() where !shared.isNew(id) && !(shared.root(of: id).map(shared.isDetached) ?? false) {
                    if reached[SyncRecordID(zone: .workspace(workspace), name: id.name)] == nil {
                        violations.append("shared: \(mac.name) holds \(id) outside any share")
                    }
                }
            }
        }
        return violations
    }

    /// Everything a Mac moved to the Trash, a step expected.
    static func trashTracesToAStep(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for mac in world.macs {
            var expected = world.expectedTrash[mac.name] ?? []
            for name in mac.trashed {
                if let index = expected.firstIndex(of: name) {
                    expected.remove(at: index)
                } else {
                    violations.append("trash: \(mac.name) trashed \(name) unexpectedly")
                }
            }
        }
        return violations
    }

    /// Participants never write a zone, create a file outside every share, or delete anything but their place in one.
    static func participantsWriteOnlyNotes(_ world: SharingWorld) -> [String] {
        world.sharedTransports.flatMap { transport -> [String] in
            let account = transport.home.account ?? ""
            return [
                transport.zoneWrites > 0 ? "writes: \(account) wrote \(transport.zoneWrites) zones" : nil,
                transport.unparentedSaves > 0 ? "writes: \(account) saved \(transport.unparentedSaves) files outside a share" : nil,
                transport.deletions > 0 ? "writes: \(account) deleted \(transport.deletions) records" : nil
            ].compactMap(\.self)
        }
    }

    /// The last content each share refused of a file is in a file of the account's own on one of its Macs, or a copy of
    /// that file is, as when the person changed it again before it went beside the owner's version.
    static func refusedEditsStayWithTheirAccount(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for transport in world.sharedTransports {
            let account = transport.home.account
            var last: [SyncRecordID: SyncRecord] = [:]
            for record in transport.refused where record.content != nil {
                last[record.id] = record
            }
            let macs = world.macs.filter { $0.cloud.account == account }
            for (id, record) in last.sorted(by: { $0.key < $1.key }) {
                let text = record.content?.data().flatMap { String(bytes: $0, encoding: .utf8) }
                let path = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path ?? ""
                let copy = ((path as NSString).lastPathComponent as NSString).deletingPathExtension + " (Your Changes)"
                let kept = macs.contains { mac in
                    mac.registry.workspaces.contains { workspace in
                        let claimed = mac.claimedPaths(in: workspace.id)
                        return mac.files(in: workspace.id).contains { file in
                            !claimed.contains(file.key) && (file.value == text || (file.key as NSString).lastPathComponent.hasPrefix(copy))
                        }
                    }
                }
                if !kept {
                    violations.append("refused: \(account ?? "") lost its refused change to \(id)")
                }
            }
        }
        return violations
    }

    /// A share holds one level, a note and its media, and each medium a shared note shows from its folder or below is
    /// in a share: its own, unless another holds it. Outside those, a stale parent is no harm.
    static func sharesHoldTheirMedia(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for owner in world.server.clouds.values.sorted(by: { $0.ownerName < $1.ownerName }) {
            let isLiveRoot = { (id: SyncRecordID) in
                owner.record(id).flatMap(\.shareName).flatMap { owner.shares[$0] } != nil
            }
            for (id, record) in owner.records.sorted(by: { $0.key < $1.key }) {
                if let parent = record.parent, owner.record(SyncRecordID(zone: id.zone, name: parent))?.parent != nil {
                    violations.append("media: \(id)'s parent has a parent itself")
                }
                if record.parent != nil, record.shareName != nil {
                    violations.append("media: \(id) is a shared note inside another share")
                }
            }
            for share in owner.shares.values.sorted(by: { $0.name < $1.name }) {
                for member in embeddedMedia(of: share.root, in: owner) {
                    let parent = owner.record(member)?.parent.map { SyncRecordID(zone: member.zone, name: $0) }
                    if parent != share.root, !(parent.map(isLiveRoot) ?? false) {
                        violations.append("media: \(member), which \(share.root) shows, is in no share")
                    }
                }
            }
        }
        return violations
    }

    /// No Mac holds back a workspace no step expected it to.
    static func nothingIsHeldBackUnexpectedly(_ world: SharingWorld) -> [String] {
        world.macs.compactMap { mac in
            let deferred = mac.sync.store?.state.deferred ?? []
            let expected = world.expectedDeferrals[mac.name] ?? []
            return deferred == expected ? nil : "held back: \(mac.name) holds back \(deferred.map(\.rawValue).sorted())"
        }
    }

    /// An account's Macs hold the same placements, and each puts a note in the workspace its placement names, where that
    /// workspace syncs there.
    static func accountsMacsAgreeOnPlacements(_ world: SharingWorld) -> [String] {
        var violations: [String] = []
        for macs in Dictionary(grouping: world.macs, by: { $0.cloud.ownerName }).values {
            for mac in macs where mac.sync.placements != macs[0].sync.placements {
                violations.append("placements: \(mac.name)'s differ from \(macs[0].name)'s")
            }
            for mac in macs {
                for (root, agreed) in mac.sync.placements.sorted(by: { $0.key < $1.key }) where mac.sync.isSyncable(agreed.workspace) {
                    if let placed = mac.sync.shared?.placed(root), placed.workspace != agreed.workspace {
                        violations.append("placements: \(mac.name) holds \(root) in \(placed.workspace.rawValue)")
                    }
                }
            }
        }
        return violations
    }

    /// The files at or below `root`'s folder that its content shows, as the server holds both.
    private static func embeddedMedia(of root: SyncRecordID, in owner: SyncTestCloud) -> [SyncRecordID] {
        guard let record = owner.record(root), let data = record.content?.data(),
              let path = SyncPayloads.decode(SyncPayloads.File.self, from: record.payload)?.path else {
            return []
        }
        var byPath: [String: SyncRecordID] = [:]
        for (id, other) in owner.records where id.zone == root.zone && other.type == .file {
            if let otherPath = SyncPayloads.decode(SyncPayloads.File.self, from: other.payload)?.path {
                byPath[otherPath] = id
            }
        }
        // Below a stand-in for the workspace, so a `..` that leaves it can't land on a top-level file.
        let base = URL(fileURLWithPath: "/workspace", isDirectory: true).appendingPathComponent((path as NSString).deletingLastPathComponent)
        let sources = MarkdownReferences.shownSources(in: MarkdownParser.parse(SourceBuffer(bytes: Array(data))))
        return sources.compactMap { source in
            guard let file = AssetAwareMover.localFile(source, in: base), file.path.hasPrefix(base.path + "/") else {
                return nil
            }
            return byPath[String(file.path.dropFirst("/workspace/".count))]
        }.sorted()
    }
}
