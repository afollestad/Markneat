import Foundation
import MarkneatKit
import Observation

/// Saving everything before the app goes, and edits a closed window left behind, apart from the app's delegate so
/// tests can drive them.
@MainActor
@Observable
package final class AppLifecycle {
    private unowned let services: AppServices
    package private(set) var isInBackground = false

    init(services: AppServices) {
        self.services = services
    }

    /// Saves everything, every window's edits under way included, and returns the sessions whose edits still didn't save.
    package func saveEverything() async -> [DocumentSession] {
        for model in services.windows.models {
            await model.finishForQuit()
        }
        await flush()
        return services.sessions.sessionsWithUnsavedChanges
    }

    /// The app went to the background, where iOS may end it unasked. The front matter field being typed in stays as it
    /// is, to type on in.
    package func enterBackground() async {
        isInBackground = true
        // First, before any window's move is waited for: nothing else is lost should iOS end the app meanwhile.
        services.windows.models.forEach { $0.keepSketch() }
        // Watching can stop at once, since it rescans as it starts again; open notes must still hear a move under way.
        services.windows.models.forEach { $0.suspendWatching() }
        // Asked for before the moves that `finishForBackground()` waits for: on a return meanwhile, locked notes are hidden,
        // and what would open them waits for the lock.
        let locking = Task.immediate { [services] in await services.notes.relock() }
        for model in services.windows.models {
            await model.finishForBackground()
        }
        await flush()
        await locking.value
        // Back already, while that ran: sync's monitor, which this would suspend, stayed presenting.
        guard isInBackground else {
            return
        }
        await services.iCloud.enterBackground()
        if isInBackground {
            stopFollowingFiles()
        }
    }

    /// `enterBackground()`'s last step, and sync's own, at once; what opens before `enterForeground()` follows nothing.
    package func stopFollowingFiles() {
        isInBackground = true
        services.windows.models.forEach { $0.suspendWatching() }
        services.sessions.suspendPresenting()
        services.iCloud.stopFollowingFiles()
    }

    package func enterForeground() {
        isInBackground = false
        services.readAgain()
        // First: the session of a file opened alone has no access to where it moved until its window follows it.
        services.windows.models.forEach { $0.resumeWatching() }
        services.sessions.resumePresenting()
        services.iCloud.enterForeground()
    }

    /// Returns once the app is in front, or as the task is cancelled.
    func inForeground() async {
        for await isAway in Observations({ [self] in isInBackground }) where !isAway {
            return
        }
    }

    private func flush() async {
        await services.sessions.flushAll()
        await services.summaries.flush()
        await services.widgets?.flush()
        // Last, as a note can start to open meanwhile: the app still answers.
        services.windows.models.filter { $0.openFile != nil }.forEach { services.workspaceState.openFileShown(in: $0.workspace) }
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
