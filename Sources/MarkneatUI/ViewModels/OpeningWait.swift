import MarkneatEditorCore

/// Something opening, shown once it has taken a moment, which the person can stop waiting for. Whoever started it opens
/// nothing once it `isCancelled`.
@MainActor
package final class OpeningWait {
    package private(set) var isCancelled = false
    private var showing: Task<Void, Never>?
    private var ending: (() -> Void)?

    package init(
        _ message: String, in window: PlatformWindow?, system: any WindowSystem, clock: any Clock<Duration> = ContinuousClock(),
        onCancel: @escaping () -> Void = {}
    ) {
        showing = Task { [weak self] in
            guard (try? await clock.sleep(for: WorkspaceWindowModel.printProgressDelay)) != nil, !Task.isCancelled, let self else {
                return
            }
            ending = system.showWait(message, in: window) { [weak self] in
                self?.isCancelled = true
                self?.end()
                onCancel()
            }
        }
    }

    package func end() {
        showing?.cancel()
        showing = nil
        ending?()
        ending = nil
    }
}
