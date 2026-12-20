import MarkneatKit

extension ReceivedNote {
    /// The lock a session showing it takes: none while its share lets it change here.
    package var shareLock: ShareLock? {
        if isDetached {
            return .detached
        }
        return isReadOnly ? .viewOnly(owner: ownerName) : nil
    }
}

extension ShareLock {
    /// Why it keeps a note from changing, as a sentence, or its rest (`startingSentence` false).
    package func message(startingSentence: Bool = true) -> String {
        switch self {
        case .viewOnly(let owner):
            "\(owner ?? (startingSentence ? "Its owner" : "its owner")) shares this note with you to view only."
        case .detached:
            "iCloud no longer lists this note as shared with you, so changes to it wouldn't reach anyone."
        }
    }
}
