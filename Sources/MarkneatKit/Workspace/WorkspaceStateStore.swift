import Foundation
import Observation

/// What this Mac remembers about one workspace's window. Paths are relative to the workspace's root, so they survive
/// a workspace rename.
public struct WorkspaceViewState: Codable, Equatable, Sendable {
    /// The open file.
    public var selectedFile: String?
    /// Whether `selectedFile` hasn't been in sight for a while yet. One still so as its window opens may have crashed or
    /// frozen the app, and would at every launch, so it isn't opened again.
    public var isOpening = false
    public var expandedFolders: Set<String> = []
    /// Files ⌘N created that still take their name from their first line (`AutoNamer`). Renaming one by hand removes
    /// it, ending auto-naming for good.
    public var autoNamedFiles: Set<String> = []
    /// Files whose images from the web the person allowed to load.
    public var remoteImageFiles: Set<String> = []
    public var showsSidebar = true
    /// Whether the window shows its file's Markdown source rather than the rendered view.
    public var showsSource = false
    /// Whether the outline inspector shows beside the file.
    public var showsOutline = false
    /// Files opened lately, the latest first, which Quick Open lists first (`fileOpened(_:in:)`).
    public var recentFiles: [String] = []
    /// The tags the sidebar lists only notes carrying all of, as first picked.
    public var tagFilters: [String] = []
    /// Notes the sidebar lists in its Pinned section rather than in their folders.
    public var pinnedFiles: Set<String> = []

    /// How many files `recentFiles` remembers.
    public static let recentFileLimit = 20

    public init() {}

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        selectedFile = try? container.decodeIfPresent(String.self, forKey: .selectedFile)
        isOpening = (try? container.decodeIfPresent(Bool.self, forKey: .isOpening)) ?? false
        expandedFolders = (try? container.decodeIfPresent(Set<String>.self, forKey: .expandedFolders)) ?? []
        autoNamedFiles = (try? container.decodeIfPresent(Set<String>.self, forKey: .autoNamedFiles)) ?? []
        remoteImageFiles = (try? container.decodeIfPresent(Set<String>.self, forKey: .remoteImageFiles)) ?? []
        showsSidebar = (try? container.decodeIfPresent(Bool.self, forKey: .showsSidebar)) ?? true
        showsSource = (try? container.decodeIfPresent(Bool.self, forKey: .showsSource)) ?? false
        showsOutline = (try? container.decodeIfPresent(Bool.self, forKey: .showsOutline)) ?? false
        recentFiles = (try? container.decodeIfPresent([String].self, forKey: .recentFiles)) ?? []
        tagFilters = (try? container.decodeIfPresent([String].self, forKey: .tagFilters)) ?? []
        pinnedFiles = (try? container.decodeIfPresent(Set<String>.self, forKey: .pinnedFiles)) ?? []
    }

    /// The file a new window opens again, if any (`isOpening`).
    public var lastNote: String? {
        isOpening ? nil : selectedFile
    }

    var isDefault: Bool {
        self == WorkspaceViewState()
    }

    private enum CodingKeys: String, CodingKey {
        case selectedFile
        case isOpening
        case expandedFolders
        case autoNamedFiles
        case remoteImageFiles
        case showsSidebar
        case showsSource
        case showsOutline
        case recentFiles
        case tagFilters
        case pinnedFiles
    }
}

/// Persists every workspace's `WorkspaceViewState` as one JSON file, rewritten on every change.
@MainActor
@Observable
public final class WorkspaceStateStore {
    public private(set) var states: [String: WorkspaceViewState] {
        didSet { pins = states.mapValues(\.pinnedFiles) }
    }
    /// Each workspace's pins as `states` holds them, read unobserved.
    @ObservationIgnored private var pins: [String: Set<String>] = [:]
    /// Told of each workspace's pins as they change, but for a move (`itemMoved`).
    @ObservationIgnored public var onPinsChanged: ((WorkspaceRef, Set<String>) -> Void)?
    @ObservationIgnored private let file: StateFile<[String: WorkspaceViewState]>
    /// How many times the file has been written, which tests count.
    @ObservationIgnored private(set) var writes = 0

    public init(fileURL: URL) {
        file = StateFile(url: fileURL)
        states = file.load() ?? [:]
        pins = states.mapValues(\.pinnedFiles)
    }

    /// Whether what's kept is yet to be read: a workspace without pins then says nothing.
    package var isUnread: Bool {
        file.isUnread
    }

    /// Takes the states once a file unread at launch reads.
    public func readAgain() {
        file.readAgain { states = $0 ?? [:] }
    }

    public func state(for workspace: WorkspaceRef) -> WorkspaceViewState {
        states[Self.key(for: workspace)] ?? WorkspaceViewState()
    }

    public func update(_ workspace: WorkspaceRef, _ transform: (inout WorkspaceViewState) -> Void) {
        update(workspace, reportingPins: true, transform)
    }

    private func update(_ workspace: WorkspaceRef, reportingPins: Bool, _ transform: (inout WorkspaceViewState) -> Void) {
        readAgain()
        let key = Self.key(for: workspace)
        let before = states[key] ?? WorkspaceViewState()
        var state = before
        transform(&state)
        if state.selectedFile == nil {
            state.isOpening = false
        }
        let stored = state.isDefault ? nil : state
        guard stored != states[key] else {
            return
        }
        states[key] = stored
        persist()
        if reportingPins, state.pinnedFiles != before.pinnedFiles {
            onPinsChanged?(workspace, state.pinnedFiles)
        }
    }

    /// Has the next launch open the workspace's file again (`WorkspaceViewState.isOpening`).
    public func openFileShown(in workspace: WorkspaceRef) {
        update(workspace) { $0.isOpening = false }
    }

    public func isAutoNamed(_ path: String, in workspace: WorkspaceRef) -> Bool {
        state(for: workspace).autoNamedFiles.contains(path)
    }

    public func setAutoNamed(_ isAutoNamed: Bool, _ path: String, in workspace: WorkspaceRef) {
        update(workspace) { state in
            if isAutoNamed {
                state.autoNamedFiles.insert(path)
            } else {
                state.autoNamedFiles.remove(path)
            }
        }
    }

    public func allowsRemoteImages(_ path: String, in workspace: WorkspaceRef) -> Bool {
        state(for: workspace).remoteImageFiles.contains(path)
    }

    public func allowRemoteImages(_ path: String, in workspace: WorkspaceRef) {
        update(workspace) { $0.remoteImageFiles.insert(path) }
    }

    /// `workspace`'s pins, read without observing `states`: a view reading them would redraw at every write to any
    /// workspace's state.
    public func unobservedPins(in workspace: WorkspaceRef) -> Set<String> {
        pins[Self.key(for: workspace)] ?? []
    }

    public func isPinned(_ path: String, in workspace: WorkspaceRef) -> Bool {
        state(for: workspace).pinnedFiles.contains(path)
    }

    public func setPins(_ paths: Set<String>, in workspace: WorkspaceRef) {
        update(workspace) { $0.pinnedFiles = paths }
    }

    public func setPinned(_ isPinned: Bool, _ path: String, in workspace: WorkspaceRef) {
        update(workspace) { state in
            if isPinned {
                state.pinnedFiles.insert(path)
            } else {
                state.pinnedFiles.remove(path)
            }
        }
    }

    /// The files with a mark a new file at the same path would take: auto-naming, web images allowed, and a folder
    /// workspace's pins. An iCloud workspace's pins aren't: sync carries them where another device moved their files,
    /// and forgetting one first would unpin it on every device.
    public func markedFiles(in workspace: WorkspaceRef) -> Set<String> {
        let state = state(for: workspace)
        let marked = state.autoNamedFiles.union(state.remoteImageFiles)
        guard case .folder = workspace else {
            return marked
        }
        return marked.union(state.pinnedFiles)
    }

    /// Forgets the marks of `paths`, files gone without Markneat moving or deleting them (in Finder, by another app), so
    /// that a new file made where one was isn't taken for it.
    public func forgetMarks(of paths: Set<String>, in workspace: WorkspaceRef) {
        update(workspace) { state in
            state.autoNamedFiles.subtract(paths)
            state.remoteImageFiles.subtract(paths)
            if case .folder = workspace {
                state.pinnedFiles.subtract(paths)
            }
        }
    }

    /// Selects `path` and puts it first among the workspace's recent files, in one write of the file.
    public func fileOpened(_ path: String, isOpening: Bool = false, in workspace: WorkspaceRef) {
        update(workspace) { state in
            state.selectedFile = path
            state.isOpening = isOpening
            state.recentFiles.removeAll { $0 == path }
            state.recentFiles.insert(path, at: 0)
            if state.recentFiles.count > WorkspaceViewState.recentFileLimit {
                state.recentFiles.removeLast(state.recentFiles.count - WorkspaceViewState.recentFileLimit)
            }
        }
    }

    /// Carries the selection, expansion, auto-named marks, remote-image permission, pins, and recency of `path` and
    /// everything below it over to `newPath`, after a rename or move inside the workspace.
    public func itemMoved(from path: String, to newPath: String, in workspace: WorkspaceRef) {
        update(workspace, reportingPins: false) { state in
            state.selectedFile = state.selectedFile.map { Self.moved($0, from: path, to: newPath) }
            state.expandedFolders = Set(state.expandedFolders.map { Self.moved($0, from: path, to: newPath) })
            state.autoNamedFiles = Set(state.autoNamedFiles.map { Self.moved($0, from: path, to: newPath) })
            state.remoteImageFiles = Set(state.remoteImageFiles.map { Self.moved($0, from: path, to: newPath) })
            state.pinnedFiles = Set(state.pinnedFiles.map { Self.moved($0, from: path, to: newPath) })
            var seen: Set<String> = []
            // A move onto a path already listed (a case-only rename) would list it twice.
            state.recentFiles = state.recentFiles.map { Self.moved($0, from: path, to: newPath) }.filter { seen.insert($0).inserted }
        }
    }

    /// What this Mac remembers of `path` and everything below it (auto-naming, web images allowed, folders open, pins), for
    /// giving it back should the item come back (`restore(_:in:)`), as undoing its move to the Trash does.
    public func marks(within path: String, in workspace: WorkspaceRef) -> ItemMarks {
        let state = state(for: workspace)
        return ItemMarks(
            autoNamed: state.autoNamedFiles.filter { Self.isWithin($0, path) },
            remoteImages: state.remoteImageFiles.filter { Self.isWithin($0, path) },
            expanded: state.expandedFolders.filter { Self.isWithin($0, path) },
            pinned: state.pinnedFiles.filter { Self.isWithin($0, path) }
        )
    }

    public func restore(_ marks: ItemMarks, in workspace: WorkspaceRef) {
        update(workspace) { state in
            state.autoNamedFiles.formUnion(marks.autoNamed)
            state.remoteImageFiles.formUnion(marks.remoteImages)
            state.expandedFolders.formUnion(marks.expanded)
            state.pinnedFiles.formUnion(marks.pinned)
        }
    }

    /// Forgets `path` and everything below it, after it's deleted or moved out of the workspace.
    public func itemRemoved(_ path: String, in workspace: WorkspaceRef) {
        update(workspace) { state in
            if let selected = state.selectedFile, Self.isWithin(selected, path) {
                state.selectedFile = nil
            }
            state.expandedFolders = state.expandedFolders.filter { !Self.isWithin($0, path) }
            state.autoNamedFiles = state.autoNamedFiles.filter { !Self.isWithin($0, path) }
            state.remoteImageFiles = state.remoteImageFiles.filter { !Self.isWithin($0, path) }
            state.pinnedFiles = state.pinnedFiles.filter { !Self.isWithin($0, path) }
            state.recentFiles = state.recentFiles.filter { !Self.isWithin($0, path) }
        }
    }

    /// Moves a folder workspace's state to its new location, after the folder itself moved.
    public func workspaceMoved(from old: WorkspaceRef, to new: WorkspaceRef) {
        readAgain()
        let oldKey = Self.key(for: old)
        let newKey = Self.key(for: new)
        guard oldKey != newKey, let state = states[oldKey] else {
            return
        }
        states[newKey] = state
        states[oldKey] = nil
        persist()
    }

    public func forget(_ workspace: WorkspaceRef) {
        readAgain()
        guard states.removeValue(forKey: Self.key(for: workspace)) != nil else {
            return
        }
        persist()
    }

    package nonisolated static func key(for workspace: WorkspaceRef) -> String {
        switch workspace {
        case .internal(let id):
            "internal:\(id.rawValue)"
        case .folder(let location):
            "folder:\(location.path)"
        case .file(let location):
            "file:\(location.path)"
        }
    }

    private static func isWithin(_ path: String, _ ancestor: String) -> Bool {
        path == ancestor || path.hasPrefix(ancestor + "/")
    }

    private static func moved(_ path: String, from old: String, to new: String) -> String {
        guard isWithin(path, old) else {
            return path
        }
        return new + path.dropFirst(old.count)
    }

    private func persist() {
        writes += 1
        // View state is a convenience; losing a write costs a remembered selection, never a document.
        try? file.save(states)
    }
}

/// What `WorkspaceStateStore` remembers of one item and what's inside it (`marks(within:in:)`).
public struct ItemMarks: Sendable, Equatable {
    public var autoNamed: Set<String>
    public var remoteImages: Set<String>
    public var expanded: Set<String>
    public var pinned: Set<String> = []

    /// Nothing remembered.
    public static let nothing = ItemMarks(autoNamed: [], remoteImages: [], expanded: [])
}
