import Foundation

/// What `SyncBaseStore` keeps: each record's base, entry and pending edit, by zone, and the rest of sync's state beside
/// them.
extension SyncBaseStore {
    /// What this Mac and the server last agreed a record held.
    struct Base: Codable, Equatable {
        /// A folder's or file's path in its workspace.
        var path: String?
        /// Where the item was here as it went, if not at `path`: one that waits for an update of Markneat (`Records.newer`)
        /// goes on naming the server's place, whatever moved here.
        var leftFrom: String?
        /// A file's content digest, or the digest of the settings payload.
        var digest: String?
        /// A workspace's name; or a shared file's name here as sync last placed it, which differs once the person renamed it.
        var name: String?
        /// The server's version, opaque.
        var systemFields: Data?
        /// The server's tag for that version (`SyncRecord.changeTag`).
        var changeTag: String?
        /// A file's `SyncPayloads.File.origin`, carried into each version this Mac sends.
        var origin: String?
        /// The path the server's version still names, once `path` followed the folder another Mac moved
        /// (`WorkspaceSync.moveEntries`), or a version naming it was placed by that move (`WorkspaceSync.placement`): a
        /// version placing the item in the same folder again, as it was or renamed, comes from a Mac that hadn't seen the
        /// move.
        var movedFrom: String?
        /// Where other Macs have the item since they took it from `path` with a folder this Mac moved
        /// (`WorkspaceSync.noteCarriedOff`): `path` itself once they brought it back, which the server's version, from before
        /// all of it, doesn't tell.
        var broughtTo: String?
        /// Whether this Mac saved the server's version, so it alone, not every Mac that has the item, sends again the item
        /// (`WorkspaceSync.sendCarriedOff`), or for a folder what others put in it (`WorkspaceSync.placement`).
        var isSavedHere: Bool?
        /// Whether the item goes out though nothing of it changed here, for the server's version to name `path`. A move made
        /// here would win over another Mac's; this doesn't.
        var isSentAgain: Bool?
        /// When the server first saved a workspace's record (`SyncRecord.serverCreatedAt`), which tells the zone this Mac
        /// agreed from one deleted and made again under its name (`WorkspaceSync.isMadeAgain`); kept for that record alone.
        var createdAt: Date?
        /// `SyncRecord.parent` and `shareName` as the server's version holds them.
        var parent: String?
        var shareName: String?
        /// The share a note is in, or was in last (`share(after:)`).
        var lastShare: String?
        /// When a shared file took its path: its version's `SyncPayloads.File.placedAt`, else that version's own time, but for
        /// another account's version that took it, when the server saved that (`placed(_:by:)`).
        var placedAt: Date?
        /// When the file last gone from here was created, which tells it, put back (`WorkspaceSync.heldDeletions`), from
        /// another given its name.
        var goneCreated: Date?

        /// The share a note is in, or was in last, as agreed after `earlier`. A version holding the same content may name one
        /// from before that: neither making a share nor ending it saves the note again.
        func share(after earlier: Base?) -> String? {
            let known = earlier?.lastShare
            return shareName ?? (digest == earlier?.digest ? known ?? lastShare : lastShare ?? known)
        }

        /// `broughtTo` when that isn't `path`: back at `path` here, the item may have to go out again (`isOwedBack`).
        var carriedTo: String? {
            broughtTo == path ? nil : broughtTo
        }

        /// This base as the server's version of `record`.
        func agreeing(with record: SyncRecord) -> Base {
            var base = self
            base.systemFields = record.systemFields
            base.changeTag = record.changeTag
            base.parent = record.parent
            base.shareName = record.shareName
            let file = record.type == .file ? SyncPayloads.decode(SyncPayloads.File.self, from: record.payload) : nil
            base.lastShare = file?.lastShare
            if record.parent == nil, record.shareName == nil {
                base.placedAt = nil
            } else if let file {
                base.placedAt = file.placedAt ?? record.trustedEditedAt
            }
            if record.type == .workspace {
                base.createdAt = record.serverCreatedAt
            }
            return base
        }
    }

    /// A folder or file as this Mac's folder last held it. The size, modification date, and file identifier say
    /// whether it changed since (a digest is computed again only then) and follow a rename.
    struct Entry: Codable, Equatable {
        var path: String
        var isFolder: Bool
        var digest: String?
        var size: Int?
        var modified: Date?
        var fileID: UInt64?
        var created: Date?
        /// Set while a compare finds nothing of it, though it stays claimed (`SharedNotesSync.claimsFound`).
        var isMissing: Bool?

        /// Whether `item`, made at its path once it was missing, is another file: one put back is as it was.
        func isMadeAnew(_ item: ScannedItem?) -> Bool {
            guard isMissing == true, let item else {
                return false
            }
            return (item.created == nil || item.created != created) && (digest == nil || item.digest != digest)
        }

        /// Whether `item`, at its path, is another file: neither its own nor a save of that, which keeps when it was created. An
        /// app that saves a new file over the old looks the same, which only listing the folder tells apart (`SyncItemMatcher`).
        func isReplaced(by item: ScannedItem?) -> Bool {
            guard let item, let fileID, !isFolder, !item.isFolder else {
                return false
            }
            return item.created != created && (item.fileID != fileID || created != nil)
        }
    }

    /// An edit not yet confirmed saved: when it was made, and a fingerprint of what it holds, so reconciling an unchanged
    /// edit again keeps its time.
    struct Pending: Codable, Equatable {
        var editedAt: Date
        /// What's queued, or `nil` for a deletion.
        var fingerprint: String?
        /// Whether the person said a deletion of a shared note may stop its share (`WorkspaceSync.waitsToStopSharing`).
        var stopsSharing: Bool?

        var isDeletion: Bool {
            fingerprint == nil
        }
    }

    /// A share of one of a zone's notes as the last fetch of it said: by its owner's Macs, and by a participant's in the
    /// shared database's store, which keep whose it is and what it lets this account do too.
    struct Share: Codable, Equatable {
        var participantCount: Int
        var byLink: Bool
        var title: String?
        var ownerName: String?
        var isReadOnly: Bool?
        var canInvite: Bool?
        var linkCanEdit: Bool?
        var people: [SharePerson]?
    }

    /// One zone's records as this Mac keeps them, by record name (`SyncRecordID.name`), saved as a file of their own.
    struct Records: Codable, Equatable {
        var bases: [String: Base] = [:]
        var entries: [String: Entry] = [:]
        var pending: [String: Pending] = [:]
        /// Records iCloud refused as too large, by the digest refused, so the same content isn't sent again.
        var tooLarge: [String: String] = [:]
        /// What each file held when last agreed, should this Mac forget the zone while its workspace stays here (kept
        /// apart, or merging again): digests by lowercased path. When they merge, a file unchanged since takes the zone's
        /// version when that supersedes it (`SyncPayloads.File.basedOn`, `origin`), and otherwise is kept beside it,
        /// unless a Welcome note merges over its templates.
        var priorDigests: [String: String] = [:]
        /// The record each of those files was, by the same path (`SyncBaseStore.wasAgreed`).
        var priorNames: [String: String] = [:]
        /// Folders by where they were before a move of them, or of a folder holding them, agreed here, by lowercased path,
        /// which a Mac that hadn't seen the move still names for an item it puts there (`WorkspaceSync.placement`): one
        /// folder's each, the last to move from it, until that one moves again or goes, or another is agreed there.
        var earlierFolders: [String: String] = [:]
        /// Whether entries followed a move heard here since the zone was last compared (`WorkspaceSync.itemMoved`):
        /// nothing of it was queued, so its changes wait for that compare, or for the listing before a fetch applies over
        /// it (`followMovesSinceCompare`); kept with the entries it describes, so a relaunch before the compare keeps it.
        var followedMoves = false
        /// The shares of the zone's notes, by their record's name (`SyncRecord.shareName`).
        var shares: [String: Share] = [:]
        /// Each shared note's latest edits, oldest first, by its record's name (`SyncBaseStore+Edits.swift`).
        var edits: [String: [Edit]] = [:]
        /// The name each account's latest version of a shared note gave (`Edit.editedOn`), by user record name, for people
        /// a share names to no one (`SharePerson.named(by:)`).
        var names: [String: String] = [:]
        /// Each shared note's links, by its record's name; kept once it's no longer shared, for the next time it is.
        var links: [String: KeptLinks] = [:]
        /// The files other people's links named, or may have, in notes that went or were theirs, by record name. Any note's
        /// first share leaves them out: it may be one of those, back under another record.
        var keptOut: [String: SharedLinks.File] = [:]
        /// What notes that went with links not read yet held, or ones other people shared, by digest, so those links count as
        /// arrived once one is back, or stays.
        var unreadNotes: Set<String> = []
        /// What was kept of the links of notes that came from elsewhere, by lowercased path, until a compare gives each a
        /// record (`WorkspaceSync.linksTravelled`).
        var travelled: [String: KeptLinks] = [:]
        /// The note each conflict copy among those was kept beside, whose links tell its own apart, by the same digest.
        var copies: [String: String] = [:]
        /// The media sync put in the place of another file, by record name, with the notes whose links were followed since:
        /// a link first seen in any other may be for the file that was there.
        var swapped: [String: Set<String>] = [:]
        /// The notes whose `links` were first kept for a share that may never be made: what those of a share made on another
        /// device meanwhile added since can't be told from them.
        var offered: Set<String> = []
        /// What the share made here for a note is named, until it comes back from the server: a request that failed may have
        /// made it all the same.
        var newShares: [String: String] = [:]
        /// The files whose latest version a newer Markneat wrote, which wait for this one to be updated.
        var newer: [String: Newer] = [:]

        init() {}

        /// A key the file lacks reads as empty, as for one another version of Markneat wrote; one that's there but can't be
        /// read fails the file, whose zone then merges again (`SyncBaseStore.loadZones`).
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            bases = try container.decodeIfPresent([String: Base].self, forKey: .bases) ?? [:]
            entries = try container.decodeIfPresent([String: Entry].self, forKey: .entries) ?? [:]
            pending = try container.decodeIfPresent([String: Pending].self, forKey: .pending) ?? [:]
            tooLarge = try container.decodeIfPresent([String: String].self, forKey: .tooLarge) ?? [:]
            priorDigests = try container.decodeIfPresent([String: String].self, forKey: .priorDigests) ?? [:]
            priorNames = try container.decodeIfPresent([String: String].self, forKey: .priorNames) ?? [:]
            earlierFolders = try container.decodeIfPresent([String: String].self, forKey: .earlierFolders) ?? [:]
            followedMoves = try container.decodeIfPresent(Bool.self, forKey: .followedMoves) ?? false
            shares = try container.decodeIfPresent([String: Share].self, forKey: .shares) ?? [:]
            edits = try container.decodeIfPresent([String: [Edit]].self, forKey: .edits) ?? [:]
            names = try container.decodeIfPresent([String: String].self, forKey: .names) ?? [:]
            links = try container.decodeIfPresent([String: KeptLinks].self, forKey: .links) ?? [:]
            keptOut = try container.decodeIfPresent([String: SharedLinks.File].self, forKey: .keptOut) ?? [:]
            unreadNotes = try container.decodeIfPresent(Set<String>.self, forKey: .unreadNotes) ?? []
            travelled = try container.decodeIfPresent([String: KeptLinks].self, forKey: .travelled) ?? [:]
            copies = try container.decodeIfPresent([String: String].self, forKey: .copies) ?? [:]
            swapped = try container.decodeIfPresent([String: Set<String>].self, forKey: .swapped) ?? [:]
            offered = try container.decodeIfPresent(Set<String>.self, forKey: .offered) ?? []
            newShares = try container.decodeIfPresent([String: String].self, forKey: .newShares) ?? [:]
            newer = try container.decodeIfPresent([String: Newer].self, forKey: .newer) ?? [:]
        }

        var isEmpty: Bool {
            bases.isEmpty && entries.isEmpty && pending.isEmpty && tooLarge.isEmpty && priorDigests.isEmpty && earlierFolders.isEmpty
                && !followedMoves && shares.isEmpty && edits.isEmpty && names.isEmpty && links.isEmpty && keptOut.isEmpty
                && unreadNotes.isEmpty && travelled.isEmpty && copies.isEmpty && swapped.isEmpty && offered.isEmpty
                && newShares.isEmpty && newer.isEmpty
        }
    }

    struct SharingDeletion: Codable, Equatable {
        var name: String
        var sharedNotes: Int
    }

    /// Everything but the records, kept in `state.json`.
    struct State: Codable, Equatable {
        /// Workspaces that stay on this Mac and no longer sync: their zone vanished without a tombstone, or their
        /// deletion on another Mac was declined.
        var detached: Set<WorkspaceID> = []
        /// Workspaces deleted on purpose, by another Mac or, once its zone is gone, this one.
        var tombstones: Set<WorkspaceID> = []
        /// When each workspace that came back here was last deleted here (`InternalWorkspaceRegistry.deletions`), by ID: an
        /// older list, put back, may still say so.
        var undoneDeletions: [String: Date] = [:]
        /// Workspaces deleted here whose tombstone must be saved before their zone is deleted.
        var outgoingTombstones: Set<WorkspaceID> = []
        /// Workspaces whose tombstone is saved and whose zone still has to be deleted.
        var outgoingZoneDeletions: Set<WorkspaceID> = []
        /// Workspaces deleted here holding shared notes, whose tombstone waits for the person to let their shares stop,
        /// by the name and shared notes each had.
        var sharingDeletions: [WorkspaceID: SharingDeletion] = [:]
        /// Workspaces another Mac deleted that sync here again, whose tombstone this Mac still has to delete, withdrawing
        /// the deletion, once what it holds of them is up (`WorkspaceSync.isUp`).
        var outgoingWithdrawals: Set<WorkspaceID> = []
        /// Workspaces whose deletion this Mac withdrew, set once its tombstone's deletion came back done (`handleSent`'s
        /// `.deleted`), synced again should their zone then be deleted with no tombstone standing
        /// (`WorkspaceSync.judgeDeletion`): the Mac that deleted one may send the zone's deletion late, as `CKSyncEngine`
        /// sends one it already holds once its network returns, after the withdrawal. Meant for the one Mac whose
        /// withdrawal went, so one makes the zone anew; one whose result was lost holds none, and keeps the workspace
        /// apart as the others do. A deletion made and withdrawn again while this Mac fetched neither as saved leaves a
        /// second holder.
        var withdrawn: Set<WorkspaceID> = []
        /// Workspaces merging with a zone another Mac made as it withdrew their deletion, asked about here or synced again
        /// with this Mac's own withdrawal owed (`WorkspaceSync.tombstoneWithdrawn`): one the whole fetch then doesn't bring
        /// was deleted late (`withdrawn`), and stays apart here, leaving the Mac that withdrew it to make its zone anew
        /// rather than both sending each note.
        var mergingWithdrawn: Set<WorkspaceID> = []
        /// Workspaces another Mac deleted, waiting for the person to confirm here.
        var awaitingConfirmation: [WorkspaceID] = []
        /// Workspaces holding records a newer Markneat wrote, held back until this one is updated.
        var deferred: Set<WorkspaceID> = []
        /// Whether the settings record was held back likewise.
        var settingsDeferred = false
        /// Whether the notes password's record was held back likewise.
        var notesLockDeferred = false
        /// `SyncBaseStore.version` when something was last deferred, so only an update fetches it all again.
        var deferredAt: Int?
        /// The transport's own state (`CKSyncEngine.State.Serialization`), saved only once what it covers is applied.
        var transportState: Data?
        /// Whether some fetched change couldn't be applied, so everything must be fetched again; cleared only once a whole
        /// fetch is applied.
        var needsRefetch = false
        /// The zones, by `SyncZone.storageKey`, with a change kept only in memory (`HeldRecords`), which `transportState`
        /// is already past.
        var holding: Set<String> = []
        /// How far this Mac's clock runs ahead of the server's, as the latest save measured it.
        var clockSkew: TimeInterval = 0
        /// Whether the copy taken before syncing starts from no bases was made, so a quit midway doesn't retake it from
        /// what was half merged.
        var backedUp = false
        /// Whether a whole fetch has been applied while workspaces sync: until then an item that never synced can't tell
        /// whether the account already holds it, so it isn't sent (`WorkspaceSync.mayGoOut`).
        var wholeFetchApplied = false
        /// Workspaces whose zone this Mac forgot or found made again, or whose changes it has yet to apply. Nothing of
        /// theirs that never synced goes out until a whole fetch has applied what the zone already holds.
        var rejoining: Set<WorkspaceID> = []
        /// Workspaces whose zone's records a fetch skipped while they were deleted or asked about here, so withdrawing that
        /// deletion fetches everything again.
        var skipped: Set<WorkspaceID> = []
        /// Each zone's records file (`Zones/<zone>.<generation>.json`), by `SyncZone.storageKey`: a save writes a zone's
        /// records to a new file before this names it, so the records and everything here change together.
        var zoneFiles: [String: Int] = [:]
        /// The account's name as its Apple Account gives it, as the last share fetched said (`SyncShareInfo.userName`).
        var userName: String?
        /// Where the notes others share with this account sit, by their placement's record name (`WorkspaceSync+Placements.swift`).
        var placements: [String: SyncPayloads.Placement] = [:]
        /// In the shared database's store, where each note's files are on this Mac, by its placement's record name: apart
        /// from `placements`, which another Mac can change before this one moves them (`SharedNotesSync`).
        var placed: [String: SyncPayloads.Placement] = [:]
        /// The notes pinned on any of the account's devices, by their pin's record name (`WorkspaceSync+Pins.swift`).
        var pins: [String: SyncPayloads.Pin] = [:]
        /// Each workspace's pinned paths here, by its ID, with the pin's record name each maps to, empty until its note
        /// has a record.
        var pinnedPaths: [String: [String: String]] = [:]
        /// Whether a whole fetch applied since this build took pins: an earlier one skipped their records, and its change
        /// token is past them.
        var pinsFetched = false
        /// Whether a whole fetch applied since this build took the notes password, which an earlier one skipped likewise.
        var notesLockFetched = false
        /// In the shared database's store, whether a damaged file lost records since a whole fetch last applied, so what
        /// they held here can't be known (`SharedNotesSync.claims`); unused in the private one.
        var recordsLost = false
        /// In the shared database's store, the notes a whole fetch no longer brought, kept here unsent, by their placement's
        /// record name (`SharedNotesSync+Ending.swift`).
        var detachedNotes: Set<String> = []
        /// In the shared database's store, the shares this account is leaving, by their note's placement record name
        /// (`SharedNotesSync.leaveDeletions`).
        var leaving: [String: LeftShare] = [:]
        /// In the shared database's store, the notes a fetch said were lost while it couldn't apply (`SharedNotesSync.noteLost`),
        /// by their placement's record name.
        var lostNotes: Set<String> = []

        init() {}

        /// Each field on its own, so damage to one doesn't lose which workspaces are held back.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func field<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
                (try? container.decodeIfPresent(T.self, forKey: key)) ?? fallback
            }
            detached = field(.detached, [])
            tombstones = field(.tombstones, [])
            undoneDeletions = field(.undoneDeletions, [:])
            outgoingTombstones = field(.outgoingTombstones, [])
            outgoingZoneDeletions = field(.outgoingZoneDeletions, [])
            sharingDeletions = field(.sharingDeletions, [:])
            outgoingWithdrawals = field(.outgoingWithdrawals, [])
            withdrawn = field(.withdrawn, [])
            mergingWithdrawn = field(.mergingWithdrawn, [])
            awaitingConfirmation = field(.awaitingConfirmation, [])
            deferred = field(.deferred, [])
            settingsDeferred = field(.settingsDeferred, false)
            notesLockDeferred = field(.notesLockDeferred, false)
            deferredAt = field(.deferredAt, nil)
            transportState = field(.transportState, nil)
            needsRefetch = field(.needsRefetch, false)
            holding = field(.holding, [])
            clockSkew = field(.clockSkew, 0)
            backedUp = field(.backedUp, false)
            wholeFetchApplied = field(.wholeFetchApplied, false)
            rejoining = field(.rejoining, [])
            skipped = field(.skipped, [])
            zoneFiles = field(.zoneFiles, [:])
            userName = field(.userName, nil)
            placements = field(.placements, [:])
            placed = field(.placed, [:])
            pins = field(.pins, [:])
            pinnedPaths = field(.pinnedPaths, [:])
            pinsFetched = field(.pinsFetched, false)
            notesLockFetched = field(.notesLockFetched, false)
            recordsLost = field(.recordsLost, false)
            detachedNotes = field(.detachedNotes, [])
            leaving = field(.leaving, [:])
            lostNotes = field(.lostNotes, [])
        }

        /// The person's choices and promises still to keep, without anything a damaged file invalidates.
        var choices: State {
            var kept = State()
            kept.detached = detached
            kept.tombstones = tombstones
            kept.outgoingTombstones = outgoingTombstones
            kept.outgoingZoneDeletions = outgoingZoneDeletions
            kept.sharingDeletions = sharingDeletions
            kept.outgoingWithdrawals = outgoingWithdrawals
            kept.withdrawn = withdrawn
            kept.awaitingConfirmation = awaitingConfirmation
            return kept
        }

        mutating func adopt(_ choices: State) {
            detached = choices.detached
            tombstones = choices.tombstones
            outgoingTombstones = choices.outgoingTombstones
            outgoingZoneDeletions = choices.outgoingZoneDeletions
            sharingDeletions = choices.sharingDeletions
            outgoingWithdrawals = choices.outgoingWithdrawals
            withdrawn = choices.withdrawn
            awaitingConfirmation = choices.awaitingConfirmation
        }
    }
}

/// The records `state.json` held itself before each zone had a file, keyed `<zone>/<name>` (`SyncRecordID.description`).
struct EarlierSyncRecords: Decodable {
    var bases: [String: SyncBaseStore.Base]?
    var entries: [String: SyncBaseStore.Entry]?
    var pending: [String: SyncBaseStore.Pending]?
    var tooLarge: [String: String]?
    /// Keyed by zone name, then lowercased path (`SyncBaseStore.Records.priorDigests`).
    var priorDigests: [String: [String: String]]?
    /// Whether one of them was there but couldn't be read, so records of any zone may be missing.
    var isDamaged = false

    private enum CodingKeys: String, CodingKey {
        case bases, entries, pending, tooLarge, priorDigests
    }

    /// Each on its own, so damage to one doesn't lose the others.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var damaged = false
        func field<T: Decodable>(_ key: CodingKeys) -> T? {
            guard container.contains(key) else {
                return nil
            }
            guard let value = try? container.decode(T.self, forKey: key) else {
                damaged = true
                return nil
            }
            return value
        }
        bases = field(.bases)
        entries = field(.entries)
        pending = field(.pending)
        tooLarge = field(.tooLarge)
        priorDigests = field(.priorDigests)
        isDamaged = damaged
    }

    /// Each zone's records, by zone; any keyed by a zone Markneat never writes are dropped.
    var byZone: [SyncZone: SyncBaseStore.Records] {
        var zones: [SyncZone: SyncBaseStore.Records] = [:]
        func place<Value>(_ values: [String: Value]?, at keyPath: WritableKeyPath<SyncBaseStore.Records, [String: Value]>) {
            for (key, value) in values ?? [:] {
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2, let zone = SyncZone(name: parts[0]) else {
                    continue
                }
                zones[zone, default: SyncBaseStore.Records()][keyPath: keyPath][parts[1]] = value
            }
        }
        place(bases, at: \.bases)
        place(entries, at: \.entries)
        place(pending, at: \.pending)
        place(tooLarge, at: \.tooLarge)
        for (name, digests) in priorDigests ?? [:] {
            if let zone = SyncZone(name: name) {
                zones[zone, default: SyncBaseStore.Records()].priorDigests = digests
            }
        }
        return zones
    }
}
