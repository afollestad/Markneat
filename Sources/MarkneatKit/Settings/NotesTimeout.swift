/// How long the notes stay unlocked while nobody uses the app, in seconds.
public enum NotesTimeout: Int, Codable, CaseIterable, Sendable {
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case oneHour = 3_600
    /// Until the app goes to the background, or the Mac sleeps or locks.
    case never = 0

    public var duration: Duration? {
        self == .never ? nil : .seconds(rawValue)
    }
}
