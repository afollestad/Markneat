// Kit can't hold the share sheet's `NSItemProvider` registration, which watchOS lacks, so its offer comes here.
// swiftlint:disable:next cloudkit_import
import CloudKit
import Foundation
import MarkneatAppCore
import MarkneatKit

extension ICloudSyncModel {
    /// Puts the share of the note at `path` on `provider` (`WorkspaceSync.shareSheetOffer`).
    func registerShare(
        ofNoteAt path: String,
        in workspace: WorkspaceID,
        on provider: NSItemProvider,
        documents: @escaping @MainActor @Sendable () async -> SharingDocuments
    ) async throws {
        guard let sync, let shareService else {
            return
        }
        let offer = try await sync.shareSheetOffer(ofNoteAt: path, in: workspace, through: shareService, documents: documents)
        let options = CKAllowedSharingOptions(
            allowedParticipantPermissionOptions: offer.isViewOnly ? .readOnly : .any,
            allowedParticipantAccessOptions: .any
        )
        if offer.lettingParticipantsInvite {
            options.allowsParticipantsToInviteOthers = true
        }
        switch offer.share {
        case .existing(let share):
            provider.registerCKShare(share, container: shareService.container, allowedSharingOptions: options)
        case .new(let make):
            provider.registerCKShare(container: shareService.container, allowedSharingOptions: options, preparationHandler: make)
        }
    }
}
