/// How long the notes stay unlocked while nobody uses the app, in seconds.
public enum NotesTimeout: Int, Codable, CaseIterable, Sendable {
    /// As soon as another app comes in front on the Mac; iOS and the watch always lock then. Unused in front, they stay
    /// unlocked as long as by default, or they'd lock while they're read.
    case immediately = -1
    case thirtySeconds = 30
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case oneHour = 3_600
    /// Until the app goes to the background, or the Mac sleeps or locks.
    case never = 0

    public var duration: Duration? {
        switch self {
        case .never: nil
        case .immediately: Self.fiveMinutes.duration
        default: .seconds(rawValue)
        }
    }
}
