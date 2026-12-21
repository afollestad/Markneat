import MarkneatKit
import Observation

extension OpenDocument {
    /// How long the front matter stays as typed before its fields are read again.
    static let frontMatterDelay = Duration.milliseconds(250)

    /// Tells `changed` the front matter's fields in `session`'s document as it loads, then again as they change,
    /// `nil` once it's let go of, until `changed` returns false. Kept apart from `start()`'s watch, which shouldn't wake for every keystroke.
    static func followFrontMatter(
        in session: DocumentSession,
        clock: any Clock<Duration>,
        _ changed: @escaping @MainActor (FrontMatterFields?) -> Bool
    ) -> Task<Void, Never> {
        Task { [session, clock] in
            // Outer nil until the document loads.
            let texts = Observations { [session] in session.document.map { $0.frontMatterText() } }
            var parsed: String??
            for await loaded in texts {
                // Let go of as its note was locked: what it said goes too, and is read anew if it opens again.
                if loaded == nil, parsed != nil {
                    parsed = nil
                    guard !Task.isCancelled, changed(nil) else {
                        return
                    }
                }
                // Typing elsewhere leaves the text as it was: it's parsed only once it changes.
                guard loaded != parsed, var text = loaded else {
                    continue
                }
                if parsed != nil {
                    // Typed, it passes through what doesn't read as it will (a field's name before its colon, a quote
                    // before its close): it's read once typing pauses.
                    do {
                        while true {
                            try await clock.sleep(for: frontMatterDelay)
                            let now = session.document?.frontMatterText()
                            guard now != text else {
                                break
                            }
                            text = now
                        }
                    } catch {
                        return
                    }
                }
                parsed = text
                // Woken as `stop()` cancelled it: the document is no longer the window's.
                guard !Task.isCancelled, changed(text.flatMap(FrontMatterFields.init(reading:))) else {
                    return
                }
            }
        }
    }
}
