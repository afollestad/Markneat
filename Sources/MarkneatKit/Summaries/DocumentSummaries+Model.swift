import Foundation

/// The model queue: one run at a time, keyed by the model text's digest, delivered to every file waiting on it.
extension DocumentSummaries {
    /// The entry a read of `input` makes: a digest already summarized takes its line without a run; a new one queues a
    /// run, keeping the line for the text before on show meanwhile. Call `runNext()` once it's stored.
    func modelEntry(for input: SummaryInput, replacing old: Entry?, stamp: SummaryStamp, lastUsed: Int) -> Entry {
        var entry = Entry(stamp: stamp, excerpt: input.excerpt, digest: input.digest, tasks: input.tasks, lastUsed: lastUsed)
        guard let digest = input.digest, let text = input.modelText else {
            return entry
        }
        // Only a file's first read shows the placeholder; after that, its model line stays until the next replaces it,
        // and an excerpt follows the text, as it would for hours behind a hold.
        let keepsLine = old?.model == .done || old?.model == .pending && old?.summary != old?.excerpt
        let meanwhile = keepsLine ? old?.summary : old.flatMap { _ in input.excerpt }
        if let old, old.digest == digest, old.model != .provisional {
            entry.model = old.model
            // A rename changes the excerpt, not the digest.
            entry.summary = old.model == .pending ? meanwhile : old.summary
        } else if let known = entries.values.first(where: { $0.digest == digest && ($0.model == .done || $0.model == .declined) })
            ?? kept.values.first(where: { $0.digest == digest }).map(Entry.init)
        {
            entry.model = known.model
            entry.summary = known.summary
        } else if summarizer.isAvailable, holds.isEmpty || meanwhile != nil {
            entry.model = .pending
            entry.summary = meanwhile
            if running?.digest != digest {
                modelTexts[digest] = text
                modelOrder.removeAll { $0 == digest }
                modelOrder.append(digest)
            }
        } else {
            entry.model = .provisional
        }
        return entry
    }

    /// Starts the next run: one a row waits on with nothing to show first, then the most recently asked for. A digest
    /// no shown row waits on is dropped before it starts.
    func runNext() {
        guard running == nil else {
            return
        }
        // Whether a shown row waiting on each digest has nothing on show.
        var waiting: [String: Bool] = [:]
        for path in watchers.keys {
            if let entry = entries[path], entry.model == .pending, let digest = entry.digest {
                waiting[digest] = waiting[digest] == true || entry.summary == nil
            }
        }
        for digest in modelOrder where waiting[digest] == nil {
            modelTexts[digest] = nil
            deliver(.unavailable, for: digest)
        }
        modelOrder.removeAll { waiting[$0] == nil }
        guard holds.isEmpty, let digest = modelOrder.last(where: { waiting[$0] == true }) ?? modelOrder.last,
            let text = modelTexts.removeValue(forKey: digest)
        else {
            resumeIfSettled()
            return
        }
        modelOrder.removeAll { $0 == digest }
        runCount += 1
        let id = runCount
        running = Run(digest: digest, text: text, id: id)
        let summarizer = summarizer
        let run = Task { await summarizer.summarize(text) }
        // A run that ignores its cancellation still frees the queue.
        let timeout = Task { [clock, modelTimeout] in
            guard (try? await clock.sleep(for: modelTimeout)) != nil else {
                return
            }
            run.cancel()
            self.finishRun(id, .unavailable)
        }
        Task {
            let outcome = await run.value
            timeout.cancel()
            self.finishRun(id, outcome)
        }
    }

    private func finishRun(_ id: Int, _ outcome: SummaryOutcome) {
        guard let running, running.id == id else {
            return
        }
        self.running = nil
        if case .rateLimited(let wait) = outcome {
            // Asked again once the wait is over, by the rows still showing a line meanwhile.
            modelTexts[running.digest] = running.text
            modelOrder.append(running.digest)
            backOff(wait)
            return
        }
        rateLimits = 0
        deliver(outcome, for: running.digest)
        runNext()
    }

    /// Gives `outcome` to every file still waiting on `digest`.
    private func deliver(_ outcome: SummaryOutcome, for digest: String) {
        for (path, var entry) in entries where entry.digest == digest && entry.model == .pending {
            switch outcome {
            case .summary(let text):
                entry.model = .done
                entry.summary = text
                keptChanged()
            case .declined:
                entry.model = .declined
                entry.summary = nil
                keptChanged()
            case .unavailable, .rateLimited:
                if entry.kept != nil {
                    keptChanged()
                }
                entry.model = .provisional
                entry.summary = nil
            }
            entries[path] = entry
            showEntry(at: path)
        }
    }
}
