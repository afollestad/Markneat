import Foundation

/// What each app knows of the machine sync runs on, which Kit can't read the same way on every platform.
public struct SyncMachine {
    /// Whether the process carries the iCloud container entitlement; `CKContainer` traps without it.
    public var isEntitled: Bool
    /// Read only once sync will run.
    public var deviceName: () -> String
    /// The login account's name, for shared edits iCloud leaves unnamed (`WorkspaceSync.sharingName`).
    public var personName: String?
    public var monitorFactory: WorkspaceChangeMonitorFactory?
    /// Marks a file someone else saved as downloaded, where the system checks one before it opens it.
    public var marksDownload: ((URL) -> Void)?

    public init(
        isEntitled: Bool,
        deviceName: @escaping () -> String,
        personName: String?,
        monitorFactory: WorkspaceChangeMonitorFactory?,
        marksDownload: ((URL) -> Void)? = nil
    ) {
        self.isEntitled = isEntitled
        self.deviceName = deviceName
        self.personName = personName
        self.monitorFactory = monitorFactory
        self.marksDownload = marksDownload
    }
}
