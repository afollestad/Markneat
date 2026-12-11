import AppKit
import MarkneatKit

/// A share link the person opened, as macOS hands it over (`AppDelegate`).
struct ShareInvitation {
    let note: SharedNoteLink
    /// Accepts the share for the signed-in account.
    let accept: @MainActor () async throws -> Void
}

extension ICloudSyncModel {
    /// Asks which workspace the note `invitation` shares goes in, starting at `suggested`, turning workspace sync on when
    /// the person agrees, then accepts it. Where the note is once the sync that follows brings it. The person's own, or
    /// one with its place already, as when they open its link again, isn't asked about.
    func receive(_ invitation: ShareInvitation, suggesting suggested: WorkspaceID?, in window: NSWindow?) async -> URL? {
        guard let sync else {
            return nil
        }
        // A link that launches Markneat: what's here is known only once sync connects.
        await starting?.value
        let note = invitation.note
        let known = sync.existingPlace(of: note)
        // With workspaces off, it comes only once they sync, which the question offers.
        let placed = syncsWorkspaces ? known : nil
        var workspace = placed ?? .notes
        if !note.isOwner, placed == nil {
            let turningOn = !syncsWorkspaces
            // Before workspaces sync none is syncable, so all are offered: `SharedNotesSync.place` sends a pick it can't use
            // to Notes. With the account's placement here, only it is: `place` keeps it over any pick.
            let here = known.flatMap(registry.workspace)?.id
            let ids = here.map { [$0] } ?? (sync.sharedNoteWorkspaces.isEmpty ? registry.workspaces.map(\.id) : sync.sharedNoteWorkspaces)
            guard let chosen = await system.chooseWorkspace(
                forSharedNote: note.title,
                among: ids.compactMap(registry.workspace),
                suggested: here ?? suggested.flatMap { ids.contains($0) ? $0 : nil } ?? .notes,
                turningOnSync: turningOn,
                in: window
            ) else {
                return nil
            }
            workspace = chosen
            if turningOn {
                await turnOnWorkspaceSync()
            }
        }
        do {
            try await invitation.accept()
        } catch {
            system.showNotice("Markneat couldn't open \(Self.named(note.title)).", detail: error.localizedDescription)
            return nil
        }
        guard let url = await sync.receive(note, into: workspace) else {
            let detail = if note.isOwner {
                syncsWorkspaces
                    ? "It's your own note, which iCloud sync brings here."
                    : "It's your own note. Turn on iCloud sync for workspaces in Settings to bring it here."
            } else {
                // The account's placement wins over the person's pick (`SharedNotesSync.place`), even one that came meanwhile.
                "It appears in “\(registry.workspace(sync.existingPlace(of: note) ?? workspace)?.name ?? "Notes")” once iCloud sync "
                    + "brings it."
            }
            system.showNotice("\(Self.named(note.title, capitalized: true)) isn't on this Mac yet.", detail: detail)
            return nil
        }
        return url
    }

    private static func named(_ title: String?, capitalized: Bool = false) -> String {
        title.map { "“\($0)”" } ?? (capitalized ? "The shared note" : "the shared note")
    }
}
