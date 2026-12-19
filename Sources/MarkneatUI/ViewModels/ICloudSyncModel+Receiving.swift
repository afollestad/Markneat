import Foundation
import MarkneatAppCore
import MarkneatKit

/// A share link the person opened.
package struct ShareInvitation {
    let note: SharedNoteLink
    /// Accepts the share for the signed-in account.
    let accept: @MainActor () async throws -> Void

    package init(note: SharedNoteLink, accept: @escaping @MainActor () async throws -> Void) {
        self.note = note
        self.accept = accept
    }
}

extension ICloudSyncModel {
    /// The invitation in a share link the person opened; `nil` for a link to anything but a note, or without iCloud.
    package func invitation(for metadata: CloudKitShareMetadata) -> ShareInvitation? {
        guard let shareService, let note = shareService.note(in: metadata) else {
            return nil
        }
        return ShareInvitation(note: note) {
            try await shareService.accept(metadata)
        }
    }

    /// Asks which workspace the note `invitation` shares goes in, starting at `suggested`, turning workspace sync on when
    /// the person agrees, then accepts it. Where the note is once the sync that follows brings it. The person's own, or
    /// one with its place already, as when they open its link again, isn't asked about.
    package func receive(
        _ invitation: ShareInvitation,
        suggesting suggested: WorkspaceID?,
        in window: PlatformWindow?,
        system: any WindowSystem
    ) async -> URL? {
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
        return await accept(invitation, into: workspace, sync: sync, in: window, system: system)
    }

    /// Accepts `invitation` and syncs, showing a wait once that takes a moment. Where the note is once it's here.
    private func accept(
        _ invitation: ShareInvitation,
        into workspace: WorkspaceID,
        sync: WorkspaceSync,
        in window: PlatformWindow?,
        system: any WindowSystem
    ) async -> URL? {
        let note = invitation.note
        let wait = OpeningWait("Opening \(Self.named(note.title))…", in: window, system: system, clock: clock)
        defer { wait.end() }
        do {
            try await invitation.accept()
        } catch {
            wait.end()
            system.showNotice("Markneat couldn't open \(Self.named(note.title)).", detail: error.localizedDescription)
            return nil
        }
        let url = await sync.receive(note, into: workspace)
        wait.end()
        guard !wait.isCancelled else {
            return nil
        }
        guard let url else {
            let detail = if note.isOwner {
                syncsWorkspaces
                    ? "It's your own note, which iCloud sync brings here."
                    : "It's your own note. Turn on iCloud sync for workspaces in Settings to bring it here."
            } else {
                // The account's placement wins over the person's pick (`SharedNotesSync.place`), even one that came meanwhile.
                "It appears in “\(registry.workspace(sync.existingPlace(of: note) ?? workspace)?.name ?? "Notes")” once iCloud sync "
                    + "brings it."
            }
            system.showNotice("\(Self.named(note.title, capitalized: true)) isn't on this device yet.", detail: detail)
            return nil
        }
        return url
    }

    private static func named(_ title: String?, capitalized: Bool = false) -> String {
        title.map { "“\($0)”" } ?? (capitalized ? "The shared note" : "the shared note")
    }
}

/// Opening a share link's note, shown once it has taken a moment, which the person can stop waiting for: the note still
/// comes, but doesn't open.
@MainActor
private final class OpeningWait {
    private(set) var isCancelled = false
    private var showing: Task<Void, Never>?
    private var ending: (() -> Void)?

    init(_ message: String, in window: PlatformWindow?, system: any WindowSystem, clock: any Clock<Duration>) {
        showing = Task { [weak self] in
            guard (try? await clock.sleep(for: WorkspaceWindowModel.printProgressDelay)) != nil, !Task.isCancelled, let self else {
                return
            }
            ending = system.showWait(message, in: window) { [weak self] in
                self?.isCancelled = true
                self?.end()
            }
        }
    }

    func end() {
        showing?.cancel()
        showing = nil
        ending?()
        ending = nil
    }
}
