import Foundation

/// Each workspace's recent and pinned notes, for the widget extension, whose sandbox keeps it from the Mac app's
/// storage and folder workspaces.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public var workspaces: [WidgetWorkspace]
    /// The workspace a widget set to Last Used shows.
    public var lastUsed: String?

    public init(workspaces: [WidgetWorkspace] = [], lastUsed: String? = nil) {
        self.workspaces = workspaces
        self.lastUsed = lastUsed
    }

    /// Lenient, as an updated extension reads what the app wrote before the update until the app runs again.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        workspaces = (try? container.decodeIfPresent([WidgetWorkspace].self, forKey: .workspaces)) ?? []
        lastUsed = try? container.decodeIfPresent(String.self, forKey: .lastUsed)
    }

    /// Falls back so that a widget set to a workspace since deleted keeps showing notes rather than nothing.
    public func workspace(_ id: String?) -> WidgetWorkspace? {
        let byID = { (id: String?) in id.flatMap { id in workspaces.first { $0.id == id } } }
        return byID(id) ?? byID(lastUsed) ?? workspaces.first
    }

    private enum CodingKeys: String, CodingKey {
        case workspaces
        case lastUsed
    }
}

public struct WidgetWorkspace: Codable, Equatable, Sendable, Identifiable {
    /// The workspace's key in `workspace-state.json` (`WorkspaceStateStore.key(for:)`), which links name it by.
    public var id: String
    public var name: String
    /// Latest first.
    public var recent: [WidgetNote]
    /// In the sidebar's order.
    public var pinned: [WidgetNote]

    public init(id: String, name: String, recent: [WidgetNote] = [], pinned: [WidgetNote] = []) {
        self.id = id
        self.name = name
        self.recent = recent
        self.pinned = pinned
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
        recent = (try? container.decodeIfPresent([WidgetNote].self, forKey: .recent)) ?? []
        pinned = (try? container.decodeIfPresent([WidgetNote].self, forKey: .pinned)) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case recent
        case pinned
    }
}

public struct WidgetNote: Codable, Equatable, Sendable, Identifiable {
    /// Relative to the workspace's root.
    public var path: String
    public var name: String
    /// The sidebar's one-line summary, once it has one.
    public var summary: String?

    public var id: String {
        path
    }

    public init(path: String, name: String, summary: String? = nil) {
        self.path = path
        self.name = name
        self.summary = summary
    }
}
