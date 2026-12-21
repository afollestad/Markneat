import Foundation

/// The Welcome note each Mac writes at first launch, from whichever release's template it ran
/// (`WelcomeTemplate.versions`).
extension WorkspaceSync {
    /// Whether `data` is a Welcome note just as a release wrote it.
    func isUntouchedWelcome(_ data: Data?) -> Bool {
        guard let data else {
            return false
        }
        return welcomeTemplates.contains { Data($0.utf8) == data }
    }

    /// This Mac's Welcome note and another Mac's, merged when this Mac has no version of it agreed on. An untouched
    /// template yields whole to the other note, this Mac's first, so it neither goes out over the other nor brings its
    /// release's lines into it. Otherwise they merge over the template each note most likely came from, the one nearest
    /// it: the older first, so a later release's lines win where neither note changed them, then the other, so edits
    /// near lines one release changed still merge. `nil` when neither merges, or either isn't text.
    func mergedWelcome(ours: Data?, theirs: Data?) -> String? {
        // Locked notes too: an untouched template yields to one, and with no line in common, a merge with one always fails.
        guard let ours = SyncFileReader.text(ours).flatMap({ String(bytes: $0, encoding: .utf8) }),
              let theirs = SyncFileReader.text(theirs).flatMap({ String(bytes: $0, encoding: .utf8) }) else {
            return nil
        }
        if isUntouchedWelcome(Data(ours.utf8)) {
            return theirs
        }
        if isUntouchedWelcome(Data(theirs.utf8)) {
            return ours
        }
        // Latest first, so a tie goes to it: a person deleting a line a release added is likelier than one typing a line
        // an earlier release had.
        let templates = welcomeTemplates.enumerated().reversed().map { ($0.offset, LineMerge.lines(of: $0.element)) }
        let origins = Set([ours, theirs].compactMap { note -> Int? in
            let lines = LineMerge.lines(of: note)
            return templates.map { ($0.0, LineMerge.difference($0.1, lines) ?? .max) }.min { $0.1 < $1.1 }?.0
        })
        return origins.sorted().lazy.compactMap { LineMerge.merge(base: self.welcomeTemplates[$0], ours: ours, theirs: theirs) }.first
    }
}
