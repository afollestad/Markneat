/// How another device's version of a file meets the copy here, decided from digests and whether theirs is locked: the
/// caller reads text only for a merge, and only once it's the way to go.
enum SyncFileMerge {
    indirect enum Resolution: Equatable, Sendable {
        /// Already the same, or only moved there: the edit here stays and goes out.
        case keepOurs
        case takeTheirs
        /// Theirs at the name, as the other devices agree, and the copy here beside it as a conflict copy.
        case setAside
        /// The copy here keeps the name, and theirs goes beside it as a conflict copy.
        case keepTheirsBeside
        /// Theirs merged by lines over the agreed text, or over a Welcome note's templates (`overWelcomeTemplates`), or
        /// `orElse` when that can't be done (`WorkspaceSync.merged`).
        case merge(overWelcomeTemplates: Bool, orElse: Resolution)
    }

    /// What `resolve` reads of the file.
    struct Sides {
        /// The copy here.
        let ours: String
        /// The version last agreed here; with nothing agreed since this Mac forgot the zone, the one agreed before.
        let agreed: String?
        let theirs: String?
        /// Whether a version is agreed since this Mac last forgot the zone.
        let hasBase: Bool
        /// The version theirs was changed from (`SyncPayloads.File.basedOn`).
        let basedOn: String?
        /// The version theirs was first sent from (`SyncPayloads.File.origin`).
        let origin: String?
        let isWelcome: Bool
        /// Whether theirs is a locked note and the copy here isn't.
        let isLockedThere: Bool
    }

    /// One unchanged here takes theirs when theirs is newer, which without a base is sure only when theirs supersedes it
    /// (changed or sent again from it); otherwise it may be older, as when a Mac that missed an edit made the zone again,
    /// so it's set aside. A Welcome note with nothing agreed merges over its templates first.
    static func resolve(_ sides: Sides) -> Resolution {
        let changedHere = sides.agreed == nil || sides.ours != sides.agreed
        if sides.ours == sides.theirs || (changedHere && sides.agreed == sides.theirs) {
            return .keepOurs
        }
        if !changedHere {
            if sides.hasBase || sides.basedOn == sides.agreed || sides.origin == sides.agreed {
                return .takeTheirs
            }
            if !sides.isWelcome {
                return .setAside
            }
        }
        let overTemplates = !sides.hasBase && sides.isWelcome
        // A Welcome note unchanged here whose merge fails goes beside theirs, as any note would have, and
        // a plain note goes beside a locked one, which never merges: kept at the name, it would go out over the lock.
        let fallback: Resolution = changedHere && !sides.isLockedThere ? .keepTheirsBeside : .setAside
        return .merge(overWelcomeTemplates: overTemplates, orElse: fallback)
    }
}
