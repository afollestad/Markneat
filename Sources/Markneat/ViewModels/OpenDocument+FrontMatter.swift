import MarkneatKit
import Observation

extension OpenDocument {
    /// How long the front matter stays as typed before its title is read again.
    static let frontMatterDelay = Duration.milliseconds(250)

    /// Tells `changed` the front matter's `title` in `session`'s document as it loads, then again as it changes, until
    /// `changed` returns false. Kept apart from `start()`'s watch, which shouldn't wake for every keystroke.
    static func followFrontMatterTitle(
        in session: DocumentSession,
        clock: any Clock<Duration>,
        _ changed: @escaping @MainActor (String?) -> Bool
    ) -> Task<Void, Never> {
        Task { [session, clock] in
            // Outer nil until the document loads.
            let texts = Observations { [session] in session.document.map { $0.frontMatterText() } }
            var parsed: String??
            for await loaded in texts {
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
                guard changed(text.flatMap { FrontMatterFields(reading: $0)?.title }) else {
                    return
                }
            }
        }
    }
}
