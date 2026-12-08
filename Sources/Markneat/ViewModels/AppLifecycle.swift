import Foundation
import MarkneatKit

/// Quitting, and edits a closed window left behind, apart from `AppDelegate` so tests can drive them.
@MainActor
final class AppLifecycle {
    private unowned let services: AppServices

    init(services: AppServices) {
        self.services = services
    }

    /// Saves everything, then asks before quitting over edits that wouldn't save. Returns whether to quit, once an
    /// update waiting on this quit has started installing, or been put back (`UpdatesModel.quitDecided`).
    func prepareToQuit() async -> Bool {
        for model in services.windows.models {
            await model.stopFolderTransfer()
            await model.stopImageImports()
            // A move under way finishes first: quitting halfway could leave its notes' links unrewritten.
            await model.transferring?.value
            model.document?.renderedEditor.finishFrontMatterInput()
            await model.document?.commitPendingText()
            await model.flushTags()
        }
        await services.sessions.flushAll()
        await services.summaries.flush()
        let unsaved = services.sessions.sessionsWithUnsavedChanges
        let shouldQuit = unsaved.isEmpty || services.system.confirmQuitLosingEdits(fileNames: unsaved.map(\.url.lastPathComponent))
        return services.updates.quitDecided(shouldQuit)
    }

    /// A window closed over edits that couldn't be saved: asks what to do for as long as they stay unsaved, doing what
    /// their situation allows (try again, keep this version, restore the file), until they save or are discarded.
    func resolveOrphaned(_ session: DocumentSession) async {
        while session.hasUnsavedChanges {
            let situation = Self.situation(of: session)
            let saving = services.system.askAboutOrphanedEdits(fileName: session.url.lastPathComponent, situation: situation)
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
