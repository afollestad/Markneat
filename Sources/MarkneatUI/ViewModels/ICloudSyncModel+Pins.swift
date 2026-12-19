import Foundation
import MarkneatKit

extension ICloudSyncModel {
    /// `workspace`'s pins changed here: an iCloud workspace's go to the account's other devices.
    func pinsChanged(_ paths: Set<String>, in workspace: WorkspaceRef) {
        guard case .internal(let id) = workspace else {
            return
        }
        sync?.setPinnedPaths(paths, in: id)
    }
}
