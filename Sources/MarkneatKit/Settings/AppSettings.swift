import Foundation

/// One setting, as iCloud sync and `AppSettings.editedAt` name it.
public enum SettingsField: String, CaseIterable, Sendable {
    case checksSpelling
    case checksGrammar
    case showsAllFiles
    case textSize

    /// Fields that describe this Mac rather than the person, which settings sync never sends or applies. Text size
    /// suits a screen: a laptop and a large display rarely want the same one.
    public var isPerMac: Bool {
        self == .textSize
    }
}

/// App-wide preferences.
///
/// Decoding never fails: a missing or invalid value falls back to its default and numbers are clamped, so settings
/// from another version (or another Mac) can't reset everything. `editedAt` records when each field last changed, on
/// whichever Mac changed it, so sync can keep the latest edit per field (`merging(_:)`). Every stored setting needs a
/// `SettingsField` case; the switches over it below are what stamp, compare, and merge the setting.
public struct AppSettings: Hashable, Sendable, Codable {
    public static let textSizeRange: ClosedRange<Double> = 10...32
    public static let defaultTextSize: Double = 15

    public var checksSpelling = true
    public var checksGrammar = false
    public var showsAllFiles = false
    /// The body text size in points; headings and code scale with it.
    public var textSize = AppSettings.defaultTextSize {
        didSet { textSize = Self.clamp(textSize) }
    }
    public internal(set) var editedAt: [SettingsField: Date] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        checksSpelling = (try? container.decodeIfPresent(Bool.self, forKey: .checksSpelling)) ?? defaults.checksSpelling
        checksGrammar = (try? container.decodeIfPresent(Bool.self, forKey: .checksGrammar)) ?? defaults.checksGrammar
        showsAllFiles = (try? container.decodeIfPresent(Bool.self, forKey: .showsAllFiles)) ?? defaults.showsAllFiles
        textSize = Self.clamp((try? container.decodeIfPresent(Double.self, forKey: .textSize)) ?? defaults.textSize)
        let stamps = (try? container.decodeIfPresent([String: Date].self, forKey: .editedAt)) ?? [:]
        // A field a newer version added is dropped rather than failing the rest.
        editedAt = Dictionary(uniqueKeysWithValues: stamps.compactMap { key, date in SettingsField(rawValue: key).map { ($0, date) } })
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(checksSpelling, forKey: .checksSpelling)
        try container.encode(checksGrammar, forKey: .checksGrammar)
        try container.encode(showsAllFiles, forKey: .showsAllFiles)
        try container.encode(textSize, forKey: .textSize)
        try container.encode(Dictionary(uniqueKeysWithValues: editedAt.map { ($0.key.rawValue, $0.value) }), forKey: .editedAt)
    }

    /// These settings with every shared field `remote` edited more recently taken from it. Per-Mac fields, and fields
    /// edited at the same moment, stay as they are.
    public func merging(_ remote: AppSettings) -> AppSettings {
        var merged = self
        for field in SettingsField.allCases where !field.isPerMac {
            guard let remoteDate = remote.editedAt[field], remoteDate > editedAt[field] ?? .distantPast else {
                continue
            }
            merged.copy(field, from: remote)
            merged.editedAt[field] = remoteDate
        }
        return merged
    }

    /// The fields whose values differ from `other`'s, ignoring when they were edited.
    func differingFields(from other: AppSettings) -> [SettingsField] {
        SettingsField.allCases.filter { field in
            switch field {
            case .checksSpelling:
                checksSpelling != other.checksSpelling
            case .checksGrammar:
                checksGrammar != other.checksGrammar
            case .showsAllFiles:
                showsAllFiles != other.showsAllFiles
            case .textSize:
                textSize != other.textSize
            }
        }
    }

    private mutating func copy(_ field: SettingsField, from other: AppSettings) {
        switch field {
        case .checksSpelling:
            checksSpelling = other.checksSpelling
        case .checksGrammar:
            checksGrammar = other.checksGrammar
        case .showsAllFiles:
            showsAllFiles = other.showsAllFiles
        case .textSize:
            textSize = other.textSize
        }
    }

    private static func clamp(_ size: Double) -> Double {
        size.isFinite ? min(max(size, textSizeRange.lowerBound), textSizeRange.upperBound) : defaultTextSize
    }

    private enum CodingKeys: String, CodingKey {
        case checksSpelling
        case checksGrammar
        case showsAllFiles
        case textSize
        case editedAt
    }
}
