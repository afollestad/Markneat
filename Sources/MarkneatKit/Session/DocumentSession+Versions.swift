import Foundation

/// Other versions of the note, which iCloud Drive hides (`ConflictVersionSource`).
extension DocumentSession {
    /// Saves the note's hidden versions beside it, or tries again after `versionFailure`. One asked for during another
    /// runs after it, as its version may have come too late for that one's look.
    public func keepOtherVersions() {
        // A shut note shows no banner; opening the lock checks the disk, which asks again.
        guard phase == .ready, !isShut, !isPresentingSuspended else {
            return
        }
        guard !isKeepingVersions else {
            keepsVersionsAgain = true
            return
        }
        isKeepingVersions = true
        Task { [weak self, versions, presenter] in
            let result = await versions.keep(presenter: presenter)
            self?.finishedKeeping(result)
        }
    }

    public func dismissKeptCopies() {
        keptCopies = []
    }

    private func finishedKeeping(_ result: ConflictVersionKeeper.Result) {
        isKeepingVersions = false
        let new = result.copies.filter { !keptCopies.contains($0) }
        if !new.isEmpty {
            keptCopies += new
        }
        if versionFailure != result.failure {
            versionFailure = result.failure
        }
        if keepsVersionsAgain {
            keepsVersionsAgain = false
            keepOtherVersions()
        }
    }
}
