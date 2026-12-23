import MarkneatKit

extension NotesTimeout {
    /// The choices on iOS and the watch, where leaving the app always locks the notes.
    package static let whereLeavingLocks = allCases.filter { $0 != .immediately }

    package var title: String {
        switch self {
        case .immediately: "Immediately"
        case .thirtySeconds: "30 seconds"
        case .oneMinute: "1 minute"
        case .fiveMinutes: "5 minutes"
        case .fifteenMinutes: "15 minutes"
        case .oneHour: "1 hour"
        case .never: "Never"
        }
    }
}
