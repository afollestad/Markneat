import AppIntents

/// Makes a note of what Siri or a shortcut hands it at a workspace's root, without showing the app. It runs in the app,
/// which must link this library and register `NewNoteWithTextRequests.handler`.
public struct NewNoteWithTextIntent: AppIntent {
    public static let title: LocalizedStringResource = "New Note with Text"
    public static let description = IntentDescription("Makes a note in a Markneat workspace, named after its first line.")

    @Parameter(title: "Text", requestValueDialog: "What should the note say?")
    public var text: String

    @Parameter(title: "Workspace")
    public var workspace: WorkspaceEntity?

    public static var parameterSummary: some ParameterSummary {
        Summary("New note saying \(\.$text) in \(\.$workspace)")
    }

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw $text.needsValueError()
        }
        let note = try await NewNoteWithTextRequests.write(text, in: workspace?.key)
        return .result(dialog: "Added “\(note.name)” to \(note.workspace).")
    }
}

/// What the app tells Siri it made.
public struct WrittenNote: Equatable, Sendable {
    public let name: String
    public let workspace: String

    public init(name: String, workspace: String) {
        self.name = name
        self.workspace = workspace
    }
}

/// Why the app made no note, which Siri says.
public struct NoteWritingError: Error, Equatable, CustomLocalizedStringResourceConvertible {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var localizedStringResource: LocalizedStringResource {
        "\(message)"
    }
}

/// Where `NewNoteWithTextIntent` hands its text and workspace key (`nil` for the last used) to the app.
@MainActor
public enum NewNoteWithTextRequests {
    /// Set at launch; a request made before then waits for it.
    public static var handler: (@MainActor (_ text: String, _ workspace: String?) async throws(NoteWritingError) -> WrittenNote)? {
        didSet {
            guard handler != nil else {
                return
            }
            let ready = waiting
            waiting = []
            ready.forEach { $0.resume() }
        }
    }

    private(set) static var waiting: [CheckedContinuation<Void, Never>] = []

    static func write(_ text: String, in workspace: String?) async throws(NoteWritingError) -> WrittenNote {
        while true {
            if let handler {
                return try await handler(text, workspace)
            }
            await withCheckedContinuation { waiting.append($0) }
        }
    }
}
