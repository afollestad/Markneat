import MarkneatAppCore

/// What went wrong in a window that its alert doesn't show yet.
final class WindowErrors {
    /// Those of the drop under way in this window, or of its undo, which show together once it ends.
    fileprivate(set) var gathered: GatheredErrors?
    /// How many were ever reported, for telling whether a step said anything.
    fileprivate(set) var count = 0
    fileprivate var waiting: [WorkspaceError] = []
}

/// What went wrong with several items, by the window each went through.
@MainActor
package final class GatheredErrors {
    fileprivate var all: [(window: WorkspaceWindowModel, error: WorkspaceError)] = []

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

    /// Shows `error`, after an alert already up: SwiftUI ignores a change to that one, which its OK would then clear unseen.
    func show(_ error: WorkspaceError) {
        if self.error == nil {
            self.error = error
        } else {
            errors.waiting.append(error)
        }
    }

    /// The alert was dismissed: the next goes up.
    package func alertClosed() {
        if error == nil, !errors.waiting.isEmpty {
            error = errors.waiting.removeFirst()
        }
    }
}
