import Foundation

extension WorkspaceSync {
    /// The workspaces a note shared with this account can go in now.
    public var sharedNoteWorkspaces: [WorkspaceID] {
        registry.workspaces.map(\.id).filter(isSyncable)
    }

    /// The workspace the note `share` shares has its place in already, here or as another of the account's Macs put it,
    /// which opening its link again keeps.
    public func existingPlace(of share: SharedNoteLink) -> WorkspaceID? {
        shared?.placed(share.root)?.workspace ?? placement(of: share.root)?.workspace
    }

    /// Puts the note `share` shares, which this account just accepted, in `workspace` unless another of its Macs placed it
    /// already, then syncs. Where the note is here once a shared fetch put it here, without waiting for the sync's sends,
    /// or else once the sync ends: the person's own, for its owner's link; `nil` while it isn't here yet.
    public func receive(_ share: SharedNoteLink, into workspace: WorkspaceID) async -> URL? {
        if !share.isOwner, let shared {
            shared.place(share.root, in: workspace)
            let key = UUID()
            await withCheckedContinuation { waiter in
                arrivals[key] = (share.root, waiter)
                Task {
                    await syncAndWait()
                    arrivals.removeValue(forKey: key)?.waiter.resume()
                }
            }
        }
        return location(of: share.root)
    }

    /// Lets each note being received that a shared fetch put here open.
    func resumeArrivals() {
        for (key, arrival) in arrivals where location(of: arrival.root) != nil {
            arrivals.removeValue(forKey: key)?.waiter.resume()
        }
    }

    /// Where the note `root` is on this Mac, this account's own or one shared with it.
    func location(of root: SyncRecordID) -> URL? {
        switch root.zone {
        case .workspace(let id):
            store?.entry(root).flatMap { entry in registry.intactDirectory(for: id)?.appendingPathComponent(entry.path) }
        case .shared:
            shared?.placed(root).flatMap { placed in
                shared?.store?.entry(root).flatMap { registry.intactDirectory(for: placed.workspace)?.appendingPathComponent($0.path) }
            }
        case .library:
            nil
        }
    }
}
