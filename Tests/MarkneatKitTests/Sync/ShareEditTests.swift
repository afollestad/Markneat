import Foundation
import Testing

@testable import MarkneatKit

struct ShareEditTests {
    private typealias Edit = SyncBaseStore.Edit

    private static func at(_ minute: Double) -> Date {
        Date(timeIntervalSince1970: minute * 60)
    }

    @Test
    func aNoteKeepsEachRunOfOnePersonsEditsAsItsLastAndOnlyTheLatestFive() {
        let edits = [
            Edit(editor: .account("_b"), date: Self.at(3)),
            Edit(editor: .thisAccount, date: Self.at(1)),
            Edit(editor: .thisAccount, date: Self.at(2)),
            Edit(editor: nil, editedOn: "Cy", date: Self.at(4)),
            Edit(editor: nil, editedOn: "Cy", date: Self.at(5)),
            Edit(editor: nil, date: Self.at(6)),
            Edit(editor: .account("_b"), date: Self.at(7)),
            Edit(editor: .thisAccount, date: Self.at(8))
        ]

        #expect(Edit.latest(edits) == [
            Edit(editor: .account("_b"), date: Self.at(3)),
            Edit(editor: nil, editedOn: "Cy", date: Self.at(5)),
            Edit(editor: nil, date: Self.at(6)),
            Edit(editor: .account("_b"), date: Self.at(7)),
            Edit(editor: .thisAccount, date: Self.at(8))
        ])
    }

    @Test(arguments: [true, false])
    func editsReadAsTheSharesPeopleItsOwnerOrThisAccount(ownsShare: Bool) {
        let ben = SharePerson(name: "Ben", role: .participant, canEdit: true, hasAccepted: true, userID: "_ben")
        let edits = [
            Edit(editor: nil, date: Self.at(1)),
            Edit(editor: .account("_ben"), editedOn: "Benjamin", date: Self.at(2)),
            Edit(editor: .account("_owner"), date: Self.at(3)),
            Edit(editor: .account("_gone"), editedOn: "Gone", date: Self.at(4)),
            Edit(editor: nil, editedOn: "Me", date: Self.at(5)),
            Edit(editor: .thisAccount, date: Self.at(6)),
            Edit(editor: nil, editedOn: "Cy", date: Self.at(7))
        ]
        let owner: ShareEdit.Owner = ownsShare ? .thisAccount : .other(name: "Ann", id: "_owner")

        let listed = ShareEdit.listed(edits, people: [ben], owner: owner, userName: "Me")

        let ownersName = ownsShare ? "Me" : "Ann"
        let byOwner = ShareEdit(name: ownersName, isCurrentUser: ownsShare, date: Self.at(3))
        #expect(listed == [
            ShareEdit(name: "Cy", isCurrentUser: false, date: Self.at(7)),
            ShareEdit(name: "Me", isCurrentUser: true, date: Self.at(6)),
            ShareEdit(name: "Gone", isCurrentUser: false, date: Self.at(4)),
            // Only a zone another account owns names its owner.
            ownsShare ? ShareEdit(name: nil, isCurrentUser: false, date: Self.at(3)) : byOwner,
            ShareEdit(name: "Ben", isCurrentUser: false, date: Self.at(2)),
            ShareEdit(name: ownersName, isCurrentUser: ownsShare, date: Self.at(1))
        ])
    }
}
