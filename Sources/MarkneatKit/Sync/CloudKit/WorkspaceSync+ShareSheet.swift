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

extension WorkspaceSync {
    /// Puts the note at `path`'s share on `provider` for the system's share sheet: the share it has, fetched now so the
    /// sheet manages it, or one made once the person picks how to share it, as making it may copy images and sync.
    /// `documents` runs just before that. A note shared with this account offers its owner's share, which only one who
    /// may invite gets this far (`sharingAvailability(ofNoteAt:in:)`).
    public func registerShare(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        on provider: NSItemProvider,
        through service: CloudKitShareService,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws {
        do {
            try await register(ofNoteAt: path, in: workspace, on: provider, through: service, documents: documents)
        } catch {
            SyncLog.logger.error("Couldn't find a note's share: \(CloudKitRecords.logReason(error), privacy: .public)")
            throw error
        }
    }

    private func register(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        on provider: NSItemProvider,
        through service: CloudKitShareService,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws {
        if let received = receivedNote(at: path, in: workspace) {
            // Whom it reaches and what they may do are its owner's: one who may only view invites others to view.
            let permissions: CKSharingParticipantPermissionOption = received.isReadOnly ? .readOnly : .any
            let options = CKAllowedSharingOptions(allowedParticipantPermissionOptions: permissions, allowedParticipantAccessOptions: .any)
            provider.registerCKShare(try await service.receivedShare(received.share), container: service.container, allowedSharingOptions: options)
            return
        }
        let options = CKAllowedSharingOptions(allowedParticipantPermissionOptions: .any, allowedParticipantAccessOptions: .any)
        options.allowsParticipantsToInviteOthers = true
        if let share = try await knownShare(at: path, in: workspace, through: service.prepareShare) {
            provider.registerCKShare(share, container: service.container, allowedSharingOptions: options)
            return
        }
        provider.registerCKShare(container: service.container, allowedSharingOptions: options) { [self] in
            try await share(path, in: workspace, holding: await documents(), through: service)
        }
    }

    private func share(
        _ path: String,
        in workspace: WorkspaceID,
        holding held: SharingDocuments,
        through service: CloudKitShareService
    ) async throws -> CKShare {
        do {
            return try await shareNote(
                at: path, in: workspace, unsavedNotes: held.unsavedNotes, rewrites: held.rewrites, through: service.prepareShare
            )
        } catch {
            // The share sheet shows only "A link couldn't be created", whatever the reason.
            SyncLog.logger.error("Couldn't share a note: \(CloudKitRecords.logReason(error), privacy: .public)")
            throw error
        }
    }
}
