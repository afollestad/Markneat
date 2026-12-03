import Foundation

/// The app's light or dark look: the Mac's own, or one of them always.
public enum AppTheme: String, CaseIterable, Codable, Sendable {
    case system
    case light
    case dark
}

/// How wide the rendered text runs: a readable column, or the window's whole width.
public enum ColumnWidth: String, CaseIterable, Codable, Sendable {
    case readable
    case full

    /// The column's widest, in points, or `nil` for the whole width.
    public var points: CGFloat? {
        self == .readable ? EditorMetrics.readableColumnWidth : nil
    }
}

/// The font a role uses (body text, headings, code): the system's (San Francisco, or SF Mono for code), New York (the
/// system's serif), or an installed family by name. Stored as one string: `system`, `newYork`, or `family:<name>`, so a
/// family named like a case still reads back as itself.
public enum FontChoice: Hashable, Sendable, Codable {
    case system
    case newYork
    case family(String)

    private static let familyPrefix = "family:"

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        switch value {
        case "system":
            self = .system
        case "newYork":
            self = .newYork
        default:
            guard value.hasPrefix(Self.familyPrefix), value.count > Self.familyPrefix.count else {
                throw DecodingError.dataCorrupted(DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown font \(value)"))
            }
            self = .family(String(value.dropFirst(Self.familyPrefix.count)))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .system:
            try container.encode("system")
        case .newYork:
            try container.encode("newYork")
        case .family(let name):
            try container.encode(Self.familyPrefix + name)
        }
    }
}
