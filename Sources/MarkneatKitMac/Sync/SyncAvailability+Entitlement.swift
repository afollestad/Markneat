import Foundation
import MarkneatKit
import Security

extension SyncAvailability {
    /// Whether the running process carries the iCloud container entitlement, which ad hoc builds and the test bundle lack.
    public static var isEntitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil),
              let containers = value as? [String] else {
            return false
        }
        return containers.contains(containerIdentifier)
    }
}
