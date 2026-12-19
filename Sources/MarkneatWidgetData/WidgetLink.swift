import Foundation

/// What a widget asks the app to do, as a URL in the build's own scheme (`WidgetEnvironment.urlScheme`), so a dev
/// build's widgets open the dev build.
public enum WidgetLink: Equatable, Sendable {
    /// Opens `path` in the workspace whose key is `workspace`.
    case open(workspace: String, path: String)
    /// Makes a note at the root of the workspace whose key is `workspace`, or of the last used.
    case new(workspace: String?)

    public func url(scheme: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        switch self {
        case let .open(workspace, path):
            components.host = Action.open.rawValue
            components.queryItems = [URLQueryItem(name: Key.workspace, value: workspace), URLQueryItem(name: Key.path, value: path)]
        case .new(let workspace):
            components.host = Action.new.rawValue
            components.queryItems = workspace.map { [URLQueryItem(name: Key.workspace, value: $0)] }
        }
        guard let url = components.url else {
            preconditionFailure("A scheme and query items always make a URL.")
        }
        return url
    }

    public init?(url: URL, scheme: String) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == scheme.lowercased() else {
            return nil
        }
        let value = { (name: String) in components.queryItems?.first { $0.name == name }?.value }
        switch components.host.flatMap(Action.init) {
        case .open:
            guard let workspace = value(Key.workspace), let path = value(Key.path), Self.staysInWorkspace(path) else {
                return nil
            }
            self = .open(workspace: workspace, path: path)
        case .new:
            self = .new(workspace: value(Key.workspace))
        case nil:
            return nil
        }
    }

    /// Any app or page can open the scheme, and a path like `../../.ssh/config` would open a file outside the workspace.
    private static func staysInWorkspace(_ path: String) -> Bool {
        !path.split(separator: "/", omittingEmptySubsequences: false).contains { ["", ".", ".."].contains($0) }
    }

    private enum Action: String {
        case open
        case new
    }

    private enum Key {
        static let workspace = "workspace"
        static let path = "path"
    }
}
