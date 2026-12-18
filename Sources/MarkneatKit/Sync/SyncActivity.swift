/// Whether sync is at work, whoever began it, the engine's own fetches and sends included.
@MainActor
public final class SyncActivity {
    public var onChange: ((Bool) -> Void)?
    /// The status before the sync under way; `nil` after sync was off.
    public private(set) var settledStatus: SyncStatus?
    var own = false {
        didSet { changed() }
    }
    var shared = false {
        didSet { changed() }
    }
    private var syncing = false {
        didSet { changed() }
    }
    private var reported = false

    var isActive: Bool {
        own || shared || syncing
    }

    func statusChanged(_ status: SyncStatus) {
        syncing = status == .syncing
        switch status {
        case .syncing: break
        case .off: settledStatus = nil
        default: settledStatus = status
        }
    }

    private func changed() {
        guard isActive != reported else {
            return
        }
        reported = isActive
        onChange?(reported)
    }
}

extension WorkspaceSync {
    func transport(isActive: Bool) {
        activity.own = isActive
    }
}
