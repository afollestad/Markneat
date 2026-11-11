import Foundation

/// Identifies an iCloud workspace, one stored inside Markneat. It stays the same across renames and Macs, so it names
/// the workspace's window and, once synced, its CloudKit zone.
public struct WorkspaceID: RawRepresentable, Hashable, Sendable, Codable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// The default "Notes" workspace. A fixed ID lets two Macs that each create it on first launch converge on one
    /// workspace instead of syncing two.
    public static let notes = WorkspaceID(rawValue: "notes")

    /// A new, globally unique ID for a workspace the user creates.
    public static func make() -> WorkspaceID {
        WorkspaceID(rawValue: UUID().uuidString.lowercased())
    }
}
