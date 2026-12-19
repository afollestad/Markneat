import Foundation
import MarkneatKit

/// Sync at work, as the sidebar's iCloud button shows it: only once it has gone on a moment, then for a moment at least,
/// so the engine's quick checks don't blink the button.
extension ICloudSyncModel {
    static let activityDelay: Duration = .milliseconds(500)
    static let activityHold: Duration = .seconds(1)

    /// `status`, but syncing only once sync has been at work a moment (`showsActivity`), whoever began it.
    package var shownStatus: SyncStatus {
        let status = status
        if showsActivity, !Self.needsAttention(status) {
            return .syncing
        }
        guard status == .syncing, let settled = sync?.activity.settledStatus else {
            return status
        }
        return settled
    }

    /// `needsAttention` by `shownStatus`, so a retry after a failure keeps its warning until the arrows show.
    package var showsAttention: Bool {
        !deletionsAwaitingConfirmation.isEmpty || Self.needsAttention(shownStatus)
    }

    func busyChanged(_ busy: Bool) {
        isBusy = busy
        if busy {
            guard !showsActivity, activityTask == nil else {
                return
            }
            activityTask = Task { [weak self, clock] in
                guard (try? await clock.sleep(for: Self.activityDelay)) != nil, !Task.isCancelled, let self else {
                    return
                }
                showsActivity = true
                guard (try? await clock.sleep(for: Self.activityHold)) != nil, !Task.isCancelled else {
                    return
                }
                activityTask = nil
                if !isBusy {
                    showsActivity = false
                }
            }
        } else if !showsActivity {
            activityTask?.cancel()
            activityTask = nil
        } else if activityTask == nil {
            showsActivity = false
        }
    }
}
