import Foundation

/// What holds the model queue. Held, no run starts, and no row waits on a placeholder: one with nothing else on show
/// shows its excerpt until the hold ends and its file is read again.
extension DocumentSummaries {
    enum Hold {
        /// The system rate-limits a background app's requests.
        case inactive
        case lowPower
        case rateLimit
    }

    static let firstBackoff = Duration.seconds(30)
    static let longestBackoff = Duration.seconds(15 * 60)

    public func setAppActive(_ isActive: Bool) {
        setHold(.inactive, !isActive)
    }

    public func setLowPowerMode(_ isOn: Bool) {
        setHold(.lowPower, isOn)
    }

    func setHold(_ hold: Hold, _ isOn: Bool) {
        guard isOn != holds.contains(hold) else {
            return
        }
        guard isOn else {
            holds.remove(hold)
            resume()
            return
        }
        holds.insert(hold)
        // The run under way still delivers.
        for (path, entry) in entries where entry.model == .pending && entry.summary == nil && entry.digest != running?.digest {
            entries[path]?.model = .provisional
            showEntry(at: path)
        }
        runNext()
    }

    /// Waits out a rate limit: `wait` when the model says, else twice the last one.
    func backOff(_ wait: Duration?) {
        rateLimits += 1
        let doubled = Self.firstBackoff * (1 << min(rateLimits - 1, 8))
        // A reset date already past would retry at once, every time.
        let wait = min(wait.flatMap { $0 > .zero ? $0 : nil } ?? doubled, Self.longestBackoff)
        setHold(.rateLimit, true)
        Task { [clock] in
            try? await clock.sleep(for: wait)
            self.setHold(.rateLimit, false)
        }
    }

    private func resume() {
        guard holds.isEmpty else {
            return
        }
        runNext()
        // Also what retries rows the model couldn't summarize before, as when Apple Intelligence was off.
        if summarizer.isAvailable {
            for path in watchers.keys where entries[path]?.model == .provisional {
                request(path)
            }
        }
    }
}
