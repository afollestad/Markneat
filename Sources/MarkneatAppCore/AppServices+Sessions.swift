import MarkneatKit

extension AppServices {
    /// Lets `owner` go of `session` as its window or screen closes; edits that won't save stay open for the app
    /// (`appOwner`) and go to `onOrphanedEdits`.
    package func letGo(_ session: DocumentSession, by owner: SessionOwner, access: FolderAccess?) async {
        if await release(session, by: owner) {
            windows.sessionReleased(at: session.url)
        } else {
            sessions.transfer(session, from: owner, to: appOwner)
            onOrphanedEdits?(session, access)
        }
    }

    /// A rewrite merged in while it saved (a link follow's, `DocumentSession.mergeRewrite`) is a new generation, saved
    /// on another round.
    private func release(_ session: DocumentSession, by owner: SessionOwner) async -> Bool {
        for _ in 0..<3 {
            let generation = session.contentGeneration
            if await sessions.release(session, by: owner) {
                return true
            }
            if session.contentGeneration == generation {
                return false
            }
        }
        return false
    }
}
