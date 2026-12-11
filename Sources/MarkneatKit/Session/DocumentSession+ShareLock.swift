import Foundation

/// Why a note another person shares with this account can't be changed here.
public enum ShareLock: Sendable, Hashable {
    /// Its owner lets this account view it only.
    case viewOnly(owner: String?)
    /// iCloud no longer lists it as shared with this account, so changes would reach no one.
    case detached
}

extension DocumentSession {
    /// Stops editing for `lock`, or lets it go on (`nil`), once uncommitted edits have landed, as `turnReadOnly(_:)` does.
    /// Saves go on: sync keeps edits from before the lock that the share refuses beside the note.
    public func lock(_ lock: ShareLock?) {
        guard lock == nil || !hasUncommittedEdits else {
            heldShareLock = lock
            return
        }
        heldShareLock = nil
        if shareLock != lock {
            shareLock = lock
        }
    }
}
