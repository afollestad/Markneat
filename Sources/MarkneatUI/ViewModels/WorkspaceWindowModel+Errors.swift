import MarkneatAppCore
import Observation

/// What went wrong in a window that its alert doesn't show yet.
@Observable
final class WindowErrors {
    /// Those of the drop under way in this window, or of its undo, which show together once it ends.
    @ObservationIgnored fileprivate(set) var gathered: GatheredErrors?
    /// How many were ever reported, for telling whether a step said anything.
    @ObservationIgnored fileprivate(set) var count = 0
    fileprivate var waiting: [WorkspaceError] = []
    /// Raises the next of `waiting` once the alert or sheet that closed is out of the way.
    @ObservationIgnored fileprivate(set) var raising: Task<Void, Never>?
}

/// What went wrong with several items, by the window each went through.
@MainActor
package final class GatheredErrors {
    fileprivate var all: [(window: WorkspaceWindowModel, error: WorkspaceError)] = []

    func add(_ others: GatheredErrors) {
        all += others.all
    }

    /// Shows them, one alert for each window, `name` being what was done to the items ("Move").
    func show(_ name: String) {
        for errors in Dictionary(grouping: all, by: { ObjectIdentifier($0.window) }).values {
            if let error = WorkspaceError.together(errors.map(\.error), name) {
                errors[0].window.show(error)
            }
        }
        // A drop's undo keeps them, and mustn't keep the windows.
        all = []
    }
}

extension WorkspaceWindowModel {
    /// Says `error` of a move or copy, or its undo: with the others of its drop, or by itself.
    func report(_ error: WorkspaceError) {
        errors.count += 1
        if let gathered = errors.gathered {
            gathered.all.append((self, error))
        } else {
            show(error)
        }
    }

    /// Runs `work`, whose errors go in `gathered`; within the window's order of operations, so no other's join them.
    func gathering<Result>(into gathered: GatheredErrors, _ work: () async throws -> Result) async rethrows -> Result {
        errors.gathered = gathered
        defer { errors.gathered = nil }
        return try await work()
    }

    /// Whether an error's alert is up, or still to come.
    var showsErrors: Bool {
        error != nil || !errors.waiting.isEmpty
    }

    /// Waits until no sheet or alert is over `window`, nor an error's still to come; `false` when cancelled first.
    func uncovers(_ window: PlatformWindow) async -> Bool {
        repeat {
            for await isShowing in Observations({ self.showsErrors }) where !isShowing {
                break
            }
            guard await editor.system.sheetsClose(in: window) else {
                return false
            }
        } while showsErrors
        return true
    }

    /// Shows `error`, after a folder transfer's sheet or an alert already up: SwiftUI ignores a change to that alert, which
    /// its OK would then clear unseen.
    func show(_ error: WorkspaceError) {
        if self.error == nil, errors.raising == nil, folderTransfer == nil {
            self.error = error
        } else {
            errors.waiting.append(error)
        }
    }

    /// What covered the window closed: the next alert goes up once that has left, as iOS never shows one raised before.
    package func coverClosed() {
        guard error == nil, errors.raising == nil else {
            return
        }
        errors.raising = Task { [weak self, errors, system = editor.system, window = hostWindow] in
            if let window {
                _ = await system.sheetsClose(in: window)
            }
            errors.raising = nil
            // Another transfer's sheet may have come up meanwhile.
            if let self, folderTransfer == nil, !errors.waiting.isEmpty {
                error = errors.waiting.removeFirst()
            }
        }
    }
}
