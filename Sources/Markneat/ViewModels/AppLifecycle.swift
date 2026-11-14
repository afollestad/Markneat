import Foundation
import MarkneatKit

/// Quitting, and edits a closed window left behind, apart from `AppDelegate` so tests can drive them.
@MainActor
final class AppLifecycle {
    private unowned let services: AppServices
    /// The files whose unsaved edits the person agreed to lose by installing an update, so the quit the update makes
    /// asks only about others; `nil` unless an update is installing.
    private var lossesAcceptedForUpdate: Set<URL>?

    init(services: AppServices) {
        self.services = services
    }

    /// Saves everything, then asks before quitting over edits that wouldn't save. Returns whether to quit.
    func prepareToQuit() async -> Bool {
        let unsaved = await saveEverything()
        if unsaved.isEmpty {
            return true
        }
        if let accepted = lossesAcceptedForUpdate, unsaved.allSatisfy({ accepted.contains($0.url) }) {
            return true
        }
        let shouldQuit = services.system.confirmQuitLosingEdits(fileNames: unsaved.map(\.url.lastPathComponent))
        if !shouldQuit {
            // The quit an update started was refused; a later one asks afresh.
            lossesAcceptedForUpdate = nil
        }
        return shouldQuit
    }

    /// Before installing an update, which quits Markneat: saves everything, and asks before going on over edits that
    /// wouldn't save. Returns whether to install.
    func confirmQuitForUpdate() async -> Bool {
        let unsaved = await saveEverything()
        guard unsaved.isEmpty || services.system.confirmQuitLosingEdits(fileNames: unsaved.map(\.url.lastPathComponent)) else {
            return false
        }
        lossesAcceptedForUpdate = Set(unsaved.map(\.url))
        return true
    }

    /// The update didn't install, so Markneat isn't quitting for it.
    func cancelQuitForUpdate() {
        lossesAcceptedForUpdate = nil
    }

    /// Commits and saves every open file, after any move under way; returns the sessions still unsaved.
    private func saveEverything() async -> [DocumentSession] {
        for model in services.windows.models {
            await model.stopFolderTransfer()
            // A move under way finishes first: quitting halfway could leave its notes' links unrewritten.
            await model.transferring?.value
            await model.document?.commitPendingText()
        }
        await services.sessions.flushAll()
        return services.sessions.sessionsWithUnsavedChanges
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
