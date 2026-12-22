import Foundation

/// One setting, as iCloud sync and `AppSettings.editedAt` name it.
public enum SettingsField: String, CaseIterable, Sendable {
    case checksSpelling
    case checksGrammar
    case showsAllFiles
    case textSize
    case theme
    case bodyFont
    case headingFont
    case codeFont
    case lineSpacing
    case columnWidth
    case checksForUpdatesAutomatically
    case syncsWorkspaces
    case syncsSettings
    case hidesCompanionApp
    case notesTimeout
    case opensNotesWithDevice

    /// Fields that describe this Mac rather than the person, which settings sync never sends or applies. Text size and
    /// column width suit a screen: a laptop and a large display rarely want the same ones. Whether to check for updates
    /// is each Mac's own call, as a managed Mac may update another way, and so is what this Mac syncs. The companion app
    /// each device offers is the other platform's. How locked notes open and lock again is up to who can reach each device.
    public var isPerMac: Bool {
        switch self {
        case .textSize, .columnWidth, .checksForUpdatesAutomatically, .syncsWorkspaces, .syncsSettings, .hidesCompanionApp, .notesTimeout,
             .opensNotesWithDevice: true
        default: false
        }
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
    /// Space between the lines of body text, in em.
    public static let lineSpacingRange: ClosedRange<Double> = 0...1
    public static let defaultLineSpacing: Double = 0.3

    public var checksSpelling = true
    public var checksGrammar = false
    public var showsAllFiles = false
    /// The body text size in points; headings and code scale with it.
    public var textSize = AppSettings.defaultTextSize {
        didSet { textSize = Self.clamp(textSize) }
    }
    public var theme = AppTheme.system
    public var bodyFont = FontChoice.system
    public var headingFont = FontChoice.system
    public var codeFont = FontChoice.system
    public var lineSpacing = AppSettings.defaultLineSpacing {
        didSet { lineSpacing = Self.clamp(lineSpacing, to: Self.lineSpacingRange, default: Self.defaultLineSpacing) }
    }
    public var columnWidth = ColumnWidth.readable
    /// Whether Markneat looks for a newer version when it opens and every 6 hours (`AppUpdateManager`).
    public var checksForUpdatesAutomatically = true
    /// Whether this Mac syncs its iCloud workspaces (`WorkspaceSync`).
    public var syncsWorkspaces = true
    /// Whether this Mac syncs these settings' shared fields with the person's other Macs.
    public var syncsSettings = true
    /// Whether Settings ▸ General hides its row offering the other platform's app.
    public var hidesCompanionApp = false
    /// How long unused locked notes stay unlocked here.
    public var notesTimeout = NotesTimeout.fiveMinutes
    /// Whether Touch ID, Face ID or the device's passcode opens locked notes once their password was typed here.
    public var opensNotesWithDevice = true
    public internal(set) var editedAt: [SettingsField: Date] = [:]

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        checksSpelling = (try? container.decodeIfPresent(Bool.self, forKey: .checksSpelling)) ?? defaults.checksSpelling
        checksGrammar = (try? container.decodeIfPresent(Bool.self, forKey: .checksGrammar)) ?? defaults.checksGrammar
        showsAllFiles = (try? container.decodeIfPresent(Bool.self, forKey: .showsAllFiles)) ?? defaults.showsAllFiles
        textSize = Self.clamp((try? container.decodeIfPresent(Double.self, forKey: .textSize)) ?? defaults.textSize)
        theme = (try? container.decodeIfPresent(AppTheme.self, forKey: .theme)) ?? defaults.theme
        bodyFont = (try? container.decodeIfPresent(FontChoice.self, forKey: .bodyFont)) ?? defaults.bodyFont
        headingFont = (try? container.decodeIfPresent(FontChoice.self, forKey: .headingFont)) ?? defaults.headingFont
        codeFont = (try? container.decodeIfPresent(FontChoice.self, forKey: .codeFont)) ?? defaults.codeFont
        let spacing = (try? container.decodeIfPresent(Double.self, forKey: .lineSpacing)) ?? defaults.lineSpacing
        lineSpacing = Self.clamp(spacing, to: Self.lineSpacingRange, default: Self.defaultLineSpacing)
        columnWidth = (try? container.decodeIfPresent(ColumnWidth.self, forKey: .columnWidth)) ?? defaults.columnWidth
        checksForUpdatesAutomatically = (try? container.decodeIfPresent(Bool.self, forKey: .checksForUpdatesAutomatically))
            ?? defaults.checksForUpdatesAutomatically
        syncsWorkspaces = (try? container.decodeIfPresent(Bool.self, forKey: .syncsWorkspaces)) ?? defaults.syncsWorkspaces
        syncsSettings = (try? container.decodeIfPresent(Bool.self, forKey: .syncsSettings)) ?? defaults.syncsSettings
        hidesCompanionApp = (try? container.decodeIfPresent(Bool.self, forKey: .hidesCompanionApp)) ?? defaults.hidesCompanionApp
        notesTimeout = (try? container.decodeIfPresent(NotesTimeout.self, forKey: .notesTimeout)) ?? defaults.notesTimeout
        opensNotesWithDevice = (try? container.decodeIfPresent(Bool.self, forKey: .opensNotesWithDevice)) ?? defaults.opensNotesWithDevice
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
        try container.encode(theme, forKey: .theme)
        try container.encode(bodyFont, forKey: .bodyFont)
        try container.encode(headingFont, forKey: .headingFont)
        try container.encode(codeFont, forKey: .codeFont)
        try container.encode(lineSpacing, forKey: .lineSpacing)
        try container.encode(columnWidth, forKey: .columnWidth)
        try container.encode(checksForUpdatesAutomatically, forKey: .checksForUpdatesAutomatically)
        try container.encode(syncsWorkspaces, forKey: .syncsWorkspaces)
        try container.encode(syncsSettings, forKey: .syncsSettings)
        try container.encode(hidesCompanionApp, forKey: .hidesCompanionApp)
        try container.encode(notesTimeout, forKey: .notesTimeout)
        try container.encode(opensNotesWithDevice, forKey: .opensNotesWithDevice)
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
            case .theme:
                theme != other.theme
            case .bodyFont:
                bodyFont != other.bodyFont
            case .headingFont:
                headingFont != other.headingFont
            case .codeFont:
                codeFont != other.codeFont
            case .lineSpacing:
                lineSpacing != other.lineSpacing
            case .columnWidth:
                columnWidth != other.columnWidth
            case .checksForUpdatesAutomatically:
                checksForUpdatesAutomatically != other.checksForUpdatesAutomatically
            case .syncsWorkspaces:
                syncsWorkspaces != other.syncsWorkspaces
            case .syncsSettings:
                syncsSettings != other.syncsSettings
            case .hidesCompanionApp:
                hidesCompanionApp != other.hidesCompanionApp
            case .notesTimeout:
                notesTimeout != other.notesTimeout
            case .opensNotesWithDevice:
                opensNotesWithDevice != other.opensNotesWithDevice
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
        case .theme:
            theme = other.theme
        case .bodyFont:
            bodyFont = other.bodyFont
        case .headingFont:
            headingFont = other.headingFont
        case .codeFont:
            codeFont = other.codeFont
        case .lineSpacing:
            lineSpacing = other.lineSpacing
        case .columnWidth:
            columnWidth = other.columnWidth
        case .checksForUpdatesAutomatically:
            checksForUpdatesAutomatically = other.checksForUpdatesAutomatically
        case .syncsWorkspaces:
            syncsWorkspaces = other.syncsWorkspaces
        case .syncsSettings:
            syncsSettings = other.syncsSettings
        case .hidesCompanionApp:
            hidesCompanionApp = other.hidesCompanionApp
        case .notesTimeout:
            notesTimeout = other.notesTimeout
        case .opensNotesWithDevice:
            opensNotesWithDevice = other.opensNotesWithDevice
        }
    }

    /// The shared fields alone, with their edit times; per-Mac fields are at their defaults, unstamped. What settings
    /// sync sends and compares, so changing a per-Mac field sends nothing.
    func sharedOnly() -> AppSettings {
        var shared = AppSettings()
        for field in SettingsField.allCases where !field.isPerMac {
            shared.copy(field, from: self)
            shared.editedAt[field] = editedAt[field]
        }
        return shared
    }

    private static func clamp(_ size: Double) -> Double {
        clamp(size, to: textSizeRange, default: defaultTextSize)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, default fallback: Double) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : fallback
    }

    private enum CodingKeys: String, CodingKey {
        case checksSpelling
        case checksGrammar
        case showsAllFiles
        case textSize
        case theme
        case bodyFont
        case headingFont
        case codeFont
        case lineSpacing
        case columnWidth
        case checksForUpdatesAutomatically
        case syncsWorkspaces
        case syncsSettings
        case hidesCompanionApp
        case notesTimeout
        case opensNotesWithDevice
        case editedAt
    }
}
