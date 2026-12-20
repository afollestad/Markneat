import AppIntents
import MarkneatWidgetData

/// A workspace a widget shows, or a control makes notes in, as the app last listed them (`WidgetSnapshot`).
public struct WorkspaceEntity: AppEntity {
    public static let typeDisplayRepresentation: TypeDisplayRepresentation = "Workspace"
    public static let defaultQuery = WorkspaceQuery()
    /// Whichever workspace the app used last, as it changes.
    public static let lastUsed = WorkspaceEntity(id: "", name: "Last Used")

    /// The workspace's key (`WidgetWorkspace.id`), empty for `lastUsed`.
    public let id: String
    public let name: String

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    /// What `WidgetSnapshot.workspace(_:)` and `WidgetLink.new(workspace:)` take: `nil` for the last used.
    public var key: String? {
        id.isEmpty ? nil : id
    }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct WorkspaceQuery: EntityQuery {
    public init() {}

    public func entities(for identifiers: [String]) async throws -> [WorkspaceEntity] {
        Self.entities(for: identifiers, in: WidgetEnvironment.main?.loadSnapshot())
    }

    public func suggestedEntities() async throws -> [WorkspaceEntity] {
        Self.choices(in: WidgetEnvironment.main?.loadSnapshot())
    }

    public func defaultResult() async -> WorkspaceEntity? {
        .lastUsed
    }

    public static func choices(in snapshot: WidgetSnapshot?) -> [WorkspaceEntity] {
        [.lastUsed] + (snapshot?.workspaces ?? []).map { WorkspaceEntity(id: $0.id, name: $0.name) }
    }

    /// A workspace since deleted, or not yet listed, stays as itself under Last Used's name: AppIntents fails an intent
    /// whose parameter resolves to nothing, where the widget and the app fall back to the last used.
    static func entities(for identifiers: [String], in snapshot: WidgetSnapshot?) -> [WorkspaceEntity] {
        let all = choices(in: snapshot)
        return identifiers.map { id in
            all.first { $0.id == id } ?? WorkspaceEntity(id: id, name: WorkspaceEntity.lastUsed.name)
        }
    }
}
