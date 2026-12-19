import AppIntents

/// Starts a note at a workspace's root, as ⌘N does. It runs in the app, which must link this library and register
/// `NewNoteRequests.handler`: the system refuses to open an app for an intent that only an extension declares.
public struct NewNoteIntent: AppIntent {
    public static let title: LocalizedStringResource = "New Note"
    public static let description = IntentDescription("Starts a note in a Markneat workspace.")
    // Deprecated, but `supportedModes = .foreground` isn't known to open the app from a Control Center control.
    public static let openAppWhenRun = true

    @Parameter(title: "Workspace")
    public var workspace: WorkspaceEntity?

    public init() {}

    public init(workspace: WorkspaceEntity?) {
        self.workspace = workspace
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        NewNoteRequests.request(workspace?.key)
        return .result()
    }
}

/// The workspace a New Note control makes notes in.
public struct NewNoteControlIntent: ControlConfigurationIntent {
    public static let title: LocalizedStringResource = "New Note"

    @Parameter(title: "Workspace")
    public var workspace: WorkspaceEntity?

    public init() {}
}

/// The workspace a widget shows the notes of, or makes them in.
public struct WorkspaceWidgetIntent: WidgetConfigurationIntent {
    public static let title: LocalizedStringResource = "Workspace"
    public static let description = IntentDescription("Choose the workspace this widget is for.")

    @Parameter(title: "Workspace")
    public var workspace: WorkspaceEntity?

    public init() {}
}

/// Where `NewNoteIntent` hands its workspace's key to the app, `nil` for the last used.
@MainActor
public enum NewNoteRequests {
    /// Set at launch; a request made before then waits for it, as one that launched the app does.
    public static var handler: ((String?) -> Void)? {
        didSet {
            guard let handler else {
                return
            }
            let waiting = pending
            pending = []
            waiting.forEach(handler)
        }
    }

    private static var pending: [String?] = []

    static func request(_ key: String?) {
        if let handler {
            handler(key)
        } else {
            pending.append(key)
        }
    }
}
