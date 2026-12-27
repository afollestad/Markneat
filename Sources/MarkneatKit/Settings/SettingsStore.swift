import Foundation
import Observation

/// Persists `AppSettings` as one JSON value in the profile's preferences and publishes changes. Read settings only
/// through it; reading the preferences directly skips the decoding fallbacks and clamping.
@MainActor
@Observable
public final class SettingsStore {
    public static let defaultsKey = "settings"

    public private(set) var settings: AppSettings
    @ObservationIgnored private let preferences: any Preferences
    /// Whether nothing was kept when last looked, which preferences that can't be read yet also say.
    @ObservationIgnored private var foundNothing = true
    @ObservationIgnored private let now: @Sendable () -> Date
    /// Told of each change made here, for settings sync to send (`WorkspaceSync`); never of one `apply(remote:)` takes.
    @ObservationIgnored var onLocalChange: (() -> Void)?

    public init(preferences: any Preferences, now: @escaping @Sendable () -> Date = { Date() }) {
        self.preferences = preferences
        self.now = now
        settings = AppSettings()
        readAgain()
    }

    /// Takes the settings kept, if none were found before; whether it did.
    @discardableResult
    public func readAgain() -> Bool {
        guard foundNothing, let data = preferences.data(forKey: Self.defaultsKey) else {
            return false
        }
        foundNothing = false
        if let kept = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = kept
        }
        return true
    }

    /// Applies a local change, stamping each field it changed with the current time.
    public func update(_ transform: (inout AppSettings) -> Void) {
        readAgain()
        var copy = settings
        transform(&copy)
        let changed = copy.differingFields(from: settings)
        guard !changed.isEmpty else {
            return
        }
        let date = now()
        for field in changed {
            copy.editedAt[field] = date
        }
        store(copy)
        onLocalChange?()
    }

    /// Takes the fields another Mac edited more recently (`AppSettings.merging(_:)`), keeping their edit times.
    public func apply(remote: AppSettings) {
        readAgain()
        let merged = settings.merging(remote)
        guard merged != settings else {
            return
        }
        store(merged)
    }

    private func store(_ updated: AppSettings) {
        settings = updated
        foundNothing = false
        if let data = try? JSONEncoder().encode(updated) {
            preferences.set(data, forKey: Self.defaultsKey)
        }
    }
}
