import MarkneatKit
import Observation

extension OpenDocument {
    func followTasksAndLock(in session: DocumentSession) -> [Task<Void, Never>] {
        [
            Self.followTasks(in: session, clock: clock) { [weak self, session] tasks in
                if !session.isProtected {
                    self?.onTasksChange?(tasks)
                }
            },
            Task { [weak self, session] in
                // `nil` until it loads.
                let states = Observations { [session] in session.isProtected ? true : session.phase == .ready ? false : nil }
                var wasPlain = false
                for await isProtected in states {
                    if isProtected == true {
                        self?.onLock?(wasPlain)
                    }
                    wasPlain = isProtected == false
                }
            }
        ]
    }

    /// Tells `changed` the task count of `session`'s document as it loads, then again once edits pause for
    /// `outlineDelay`, whenever it differs.
    static func followTasks(
        in session: DocumentSession,
        clock: any Clock<Duration>,
        _ changed: @escaping @MainActor (TaskProgress) -> Void
    ) -> Task<Void, Never> {
        Task { [session, clock] in
            // Nil until the document loads. A save's re-basing changes the document but not its generation.
            let generations = Observations { [session] in session.document.map { _ in session.contentGeneration } }
            var counted: Int?
            var reported: TaskProgress?
            for await loaded in generations {
                guard var generation = loaded, generation != counted else {
                    continue
                }
                if counted != nil {
                    guard let paused = await pause(session, from: generation, clock: clock) else {
                        return
                    }
                    generation = paused
                }
                guard let document = session.document else {
                    continue
                }
                let tasks = await TaskProgress.ofOpenDocument(document)
                guard !Task.isCancelled else {
                    return
                }
                // An edit landed meanwhile: its generation comes next.
                guard session.contentGeneration == generation else {
                    continue
                }
                counted = generation
                if tasks != reported {
                    reported = tasks
                    changed(tasks)
                }
            }
        }
    }

    /// The generation `session` holds once it has gone `outlineDelay` without an edit since `generation`; `nil` when
    /// cancelled.
    private static func pause(_ session: DocumentSession, from generation: Int, clock: any Clock<Duration>) async -> Int? {
        var generation = generation
        while true {
            guard (try? await clock.sleep(for: outlineDelay)) != nil else {
                return nil
            }
            guard session.contentGeneration != generation else {
                return generation
            }
            generation = session.contentGeneration
        }
    }
}
