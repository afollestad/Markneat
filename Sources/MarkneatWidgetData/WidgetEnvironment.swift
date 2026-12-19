import Foundation

/// The App Group and URL scheme a build's widgets share with it, from the Info.plist keys `MarkneatAppGroup` and
/// `MarkneatURLScheme` that the app and its widget extension both carry.
public struct WidgetEnvironment: Equatable, Sendable {
    public let appGroup: String
    public let urlScheme: String

    public init(appGroup: String, urlScheme: String) {
        self.appGroup = appGroup
        self.urlScheme = urlScheme
    }

    /// `nil` for a process without both keys, which then has no widgets to update.
    public init?(info: [String: Any]?) {
        guard let appGroup = info?[Self.appGroupKey] as? String, !appGroup.isEmpty,
              let urlScheme = info?[Self.urlSchemeKey] as? String, !urlScheme.isEmpty else {
            return nil
        }
        self.init(appGroup: appGroup, urlScheme: urlScheme)
    }

    public static var main: WidgetEnvironment? {
        WidgetEnvironment(info: Bundle.main.infoDictionary)
    }

    /// macOS gives a container whether or not the process is entitled to the group, and touching one it isn't entitled
    /// to asks the person.
    public var snapshotURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            .map(WidgetSnapshotFile.url(inContainer:))
    }

    /// What the app last wrote; `nil` before it has.
    public func loadSnapshot() -> WidgetSnapshot? {
        snapshotURL.map(WidgetSnapshotFile.init(url:))?.load()
    }

    static let appGroupKey = "MarkneatAppGroup"
    static let urlSchemeKey = "MarkneatURLScheme"
}
