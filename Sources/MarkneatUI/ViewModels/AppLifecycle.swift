import Foundation
import MarkneatKit

/// Saving everything before the app goes, and edits a closed window left behind, apart from the app's delegate so
/// tests can drive them.
@MainActor
package final class AppLifecycle {
    private unowned let services: AppServices
    private var isInBackground = false

    init(services: AppServices) {
        self.services = services
    }

    /// Saves everything, every window's edits under way included, and returns the sessions whose edits still didn't save.
    package func saveEverything() async -> [DocumentSession] {
        for model in services.windows.models {
            await model.stopFolderTransfer()
            await model.stopImageImports()
            // A move under way finishes first: quitting halfway could leave its notes' links unrewritten.
            await model.transferring?.value
            model.document?.renderedEditor.finishFrontMatterInput()
            await commitTyping(in: model)
        }
        await flush()
        return services.sessions.sessionsWithUnsavedChanges
    }

    /// The app went to the background, where iOS may end it unasked. The front matter field being typed in stays as it
    /// is, to type on in.
    package func enterBackground() async {
        isInBackground = true
        // Watching can stop at once, since it rescans as it starts again; open notes must still hear a move under way.
        services.windows.models.forEach { $0.suspendWatching() }
        for model in services.windows.models {
            await model.transferring?.value
            await commitTyping(in: model)
        }
        await flush()
        // Back already, while that ran: sync's monitor, which this would suspend, stayed presenting.
        guard isInBackground else {
            return
        }
        await services.iCloud.enterBackground()
        if isInBackground {
            stopFollowingFiles()
        }
    }

    /// `enterBackground()`'s last step, at once.
    package func stopFollowingFiles() {
        services.windows.models.forEach { $0.suspendWatching() }
        services.sessions.sessions.forEach { $0.suspendPresenting() }
    }

    package func enterForeground() {
        isInBackground = false
        services.windows.models.forEach { $0.resumeWatching() }
        services.sessions.sessions.forEach { $0.resumePresenting() }
        services.iCloud.enterForeground()
    }

    private func commitTyping(in model: WorkspaceWindowModel) async {
        await model.document?.commitPendingText()
        await model.flushTags()
    }

    private func flush() async {
        await services.sessions.flushAll()
        await services.summaries.flush()
        await services.widgets?.flush()
    }

    /// A window closed over edits that couldn't be saved: asks what to do for as long as they stay unsaved, doing what
    /// their situation allows (try again, keep this version, restore the file), until they save or are discarded.
    /// `access` is the closed window's folder access, without which an iOS build can't save there.
    package func resolveOrphaned(_ session: DocumentSession, holding access: FolderAccess?) async {
        defer { withExtendedLifetime(access) {} }
        while session.hasUnsavedChanges {
            let situation = Self.situation(of: session)
            let saving = await services.system.askAboutOrphanedEdits(fileName: session.url.lastPathComponent, situation: situation)
            // Nothing saves a read-only file's edits, whatever the answer.
            guard saving, situation != .readOnly else {
                await services.sessions.release(session, by: services.appOwner, discardingChanges: true)
                services.windows.sessionReleased(at: session.url)
                return
            }
            switch situation {
            case .saveFailed:
                await session.save()
            case .conflict:
                await session.keepMine()
            case .deleted:
                await session.recreate()
            case .readOnly:
                return
            }
        }
        await services.sessions.release(session, by: services.appOwner)
        services.windows.sessionReleased(at: session.url)
    }

    static func situation(of session: DocumentSession) -> UnsavedEditsSituation {
        if session.hasConflict {
            .conflict
        } else if session.isDeleted {
            .deleted
        } else if session.readOnlyReason != nil {
            .readOnly
        } else {
            .saveFailed(session.saveFailure)
        }
    }
}
