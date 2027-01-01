import Foundation

/// What the app asks of the system beyond its own files that needs no window: the file browser, the Open panel, links,
/// and alerts. Tests inject a fake, so nothing reaches the real ones.
@MainActor
package protocol AppSystem: AnyObject {
    func reveal(_ urls: [URL])
    func openExternally(_ url: URL)
    /// The system's iCloud settings, where the person signs in or turns on iCloud Drive.
    func openICloudSettings()
    /// What the device's own check asks for.
    var deviceCheck: DeviceCheck { get }
    /// Whether the system hands over a file without access to its folder, which then opens alone (`WorkspaceRef.file`).
    var opensFilesAlone: Bool { get }
    /// The files and folders the person picks in an Open panel, or none when they cancel.
    func chooseItemsToOpen() async -> [URL]
    /// Asks what to do with edits to `fileName` that couldn't be saved as its window closed: `true` does what
    /// `situation` allows to save them (try again, keep this version, restore the file), `false` discards them.
    func askAboutOrphanedEdits(fileName: String, situation: UnsavedEditsSituation) async -> Bool
    /// Asks whether a deletion made here may stop sharing: `true` stops it, `false` brings back what it deleted.
    func askToStopSharing(_ message: String, detail: String) async -> Bool
    /// Tells the person something they can only acknowledge.
    func showNotice(_ message: String, detail: String)
}

/// How a device tells its owner, for what can open the notes in place of their password.
package enum DeviceCheck: Sendable {
    case touchID
    case faceID
    case opticID
    /// Its passcode or login password alone.
    case passcode
}

/// What stands between a closed window's edits and the disk.
package enum UnsavedEditsSituation: Equatable {
    case saveFailed(String?)
    /// The file changed on disk meanwhile.
    case conflict
    case deleted
    /// The file can't be written any more: nothing saves it.
    case readOnly

    package var explanation: String {
        switch self {
        case .saveFailed(let reason):
            (reason.map { $0 + " " } ?? "") + "Try saving again, or discard them?"
        case .conflict:
            "The file changed on disk while you were editing it. Keep your version, or discard your changes?"
        case .deleted:
            "The file was deleted. Restore it with your changes, or discard them?"
        case .readOnly:
            "The file is read-only now, so they can't be saved."
        }
    }

    /// The button that saves, or `nil` when nothing can.
    package var saveAction: String? {
        switch self {
        case .saveFailed:
            "Try Again"
        case .conflict:
            "Keep My Version"
        case .deleted:
            "Restore"
        case .readOnly:
            nil
        }
    }
}
