import CloudKit
import Foundation

/// Who a share names, as sync keeps them (`SharePerson`).
extension CloudKitRecords {
    /// What sync reads of one of a share's participants.
    struct ShareParticipant {
        let id: String
        let role: CKShare.ParticipantRole
        let permission: CKShare.ParticipantPermission
        let status: CKShare.ParticipantAcceptanceStatus
        let name: String?
        /// The email address or phone number its `lookupInfo` names.
        let contact: String?
        /// Whether it has a `lookupInfo` at all (`isPerson`).
        let isNamed: Bool

        init(_ participant: CKShare.Participant) {
            let lookup = participant.userIdentity.lookupInfo
            id = participant.participantID
            role = participant.role
            permission = participant.permission
            status = participant.acceptanceStatus
            name = CloudKitRecords.name(of: participant)
            contact = lookup?.emailAddress ?? lookup?.phoneNumber
            isNamed = lookup != nil
        }

        init(
            id: String, role: CKShare.ParticipantRole, permission: CKShare.ParticipantPermission = .readWrite,
            status: CKShare.ParticipantAcceptanceStatus = .accepted, name: String? = nil, contact: String? = nil
        ) {
            self.id = id
            self.role = role
            self.permission = permission
            self.status = status
            self.name = name
            self.contact = contact
            isNamed = contact != nil
        }
    }

    static func people(of share: CKShare) -> [SharePerson] {
        people(share.participants.map(ShareParticipant.init), current: share.currentUserParticipant.map(ShareParticipant.init))
    }

    /// The owner and those `isPerson` counts, as `current` keeps them (`SharePerson.contact`); never a link joiner's contact.
    static func people(_ participants: [ShareParticipant], current: ShareParticipant?) -> [SharePerson] {
        let ownerReads = current?.role == .owner
        let people = participants.filter { $0.role == .owner || isPerson($0.role, $0.status, isNamed: $0.isNamed) }.map { participant in
            let role = participant.role
            return SharePerson(
                name: participant.name,
                contact: ownerReads && role != .owner && role != .publicUser ? participant.contact : nil,
                role: role == .owner ? .owner : role == .administrator ? .administrator : .participant,
                canEdit: role == .owner || participant.permission == .readWrite,
                hasAccepted: role == .owner || participant.status == .accepted,
                isCurrentUser: participant.id == current?.id
            )
        }
        return SharePerson.listed(people)
    }
}
