import CloudKit
import Foundation

/// What the app's documents hold as a note is shared (`WorkspaceSync.shareNote`): the notes whose edits aren't saved
/// after saving what it could, and the rewrites open notes merge.
public struct SharingDocuments: Sendable {
    public let unsavedNotes: [URL]
    public let rewrites: RewriteExpectations?

    public init(unsavedNotes: [URL], rewrites: RewriteExpectations?) {
        self.unsavedNotes = unsavedNotes
        self.rewrites = rewrites
    }
}

/// What the share sheet offers for a note (`WorkspaceSync.shareSheetOffer`), which the app puts on the sheet's
/// `NSItemProvider`.
public struct ShareSheetOffer: Sendable {
    public enum Share: Sendable {
        case existing(CKShare)
        /// Made once the person picks how to share it, as making it may copy images and sync.
        case new(@Sendable () async throws -> CKShare)
    }

    public let share: Share
    /// Whether the people it reaches may only view, as the owner of a note shared with this account read-only chose.
    public let isViewOnly: Bool
    /// Whether they may invite others, which only this account's own shares allow; a received note's leaves the
    /// sheet's default.
    public let lettingParticipantsInvite: Bool
}

extension WorkspaceSync {
    /// The share sheet's offer for the note at `path`: the share it has, fetched now so the sheet manages it, or one made
    /// once the person picks how to share it. `documents` runs just before that. A note shared with this account offers
    /// its owner's share, which only one who may invite gets this far (`sharingAvailability(ofNoteAt:in:)`).
    public func shareSheetOffer(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        through service: CloudKitShareService,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws -> ShareSheetOffer {
        do {
            return try await offer(ofNoteAt: path, in: workspace, through: service, documents: documents)
        } catch {
            SyncLog.logger.error("Couldn't find a note's share: \(CloudKitRecords.logReason(error), privacy: .public)")
            throw error
        }
    }

    private func offer(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        through service: CloudKitShareService,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws -> ShareSheetOffer {
        if let received = receivedNote(at: path, in: workspace) {
            // Whom it reaches and what they may do are its owner's: one who may only view invites others to view.
            let share = try await service.receivedShare(received.share)
            return ShareSheetOffer(share: .existing(share), isViewOnly: received.isReadOnly, lettingParticipantsInvite: false)
        }
        guard let note = await noteToShare(at: path, in: workspace) else {
            throw CloudKitShareError.notSynced
        }
        if let share = try await knownShare(note.id, through: service.prepareShare) {
            return ShareSheetOffer(share: .existing(share), isViewOnly: false, lettingParticipantsInvite: true)
        }
        let make: @Sendable () async throws -> CKShare = { [self] in
            try await share(note, holding: await documents(), through: service)
        }
        return ShareSheetOffer(share: .new(make), isViewOnly: false, lettingParticipantsInvite: true)
    }

    private func share(
        _ note: SharedMedia.Note,
        holding held: SharingDocuments,
        through service: CloudKitShareService
    ) async throws -> CKShare {
        do {
            return try await shareNote(note, unsavedNotes: held.unsavedNotes, rewrites: held.rewrites, through: service.prepareShare)
        } catch {
            // The share sheet shows only "A link couldn't be created", whatever the reason.
            SyncLog.logger.error("Couldn't share a note: \(CloudKitRecords.logReason(error), privacy: .public)")
            throw error
        }
    }
}
