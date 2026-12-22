import Foundation

/// Why undoing a file operation was refused: it never writes over what changed since.
public enum FileUndoError: Error, Equatable, Sendable, LocalizedError {
    /// What the operation left is gone: moved, renamed, or deleted since, here or on another Mac.
    case gone(URL)
    /// Something else now holds the place it would go back to.
    case placeTaken(URL)
    /// It changed since, which undoing would write over.
    case changed(URL)
    /// It's a locked note, whose key undoing needs.
    case locked(URL)

    public var errorDescription: String? {
        switch self {
        case .gone(let url):
            "“\(url.lastPathComponent)” isn't where Markneat left it anymore."
        case .placeTaken(let url):
            "Something named “\(url.lastPathComponent)” is already where it would go back to."
        case .changed(let url):
            "“\(url.lastPathComponent)” changed since, so Markneat won't undo this: it could lose or break that change."
        case .locked(let url):
            "“\(url.lastPathComponent)” is locked. Unlock it, then try again."
        }
    }
}
