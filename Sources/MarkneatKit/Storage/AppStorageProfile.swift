import Foundation
import MarkneatWidgetData

/// Where Markneat keeps everything it writes for itself. Every such path derives from this profile, so the test suites
/// and the dev build never touch the release build's data.
///
/// `@unchecked Sendable` because `UserDefaults` is documented thread-safe, `MemoryPreferences` locks, and the profile is
/// immutable once made.
public struct AppStorageProfile: @unchecked Sendable {
    public let applicationSupportDirectory: URL
    /// Settings and one-time flags (`SettingsStore`).
    public let preferences: any Preferences
    /// Only ephemeral profiles may be wiped; `cleanUp()` refuses everything else.
    public let isEphemeral: Bool
    /// Deletions wait in Markneat's own Recently Deleted (`RecentlyDeletedTrash`), for a container with no Trash.
    private(set) var keepsRecentlyDeleted = false
    /// The system's Trash, which watchOS lacks (`SystemTrash`), so an App Group's app hands it in.
    private var systemTrash: (any FileTrashing)?
    /// Where the widgets' snapshot goes (`WidgetSnapshotFile`); `nil` for a profile that must leave the build's widgets
    /// alone.
    public private(set) var widgetSnapshotURL: URL?
    /// What the device's Keychain keeps the notes' keys under; `nil` for a profile that must stay out of it.
    public private(set) var keychainService: String?

    /// Scoped by bundle identifier, so "Markneat Dev" (`com.afollestad.markneat.debug`) keeps its own Application Support
    /// folder and preferences domain beside the release build's.
    @available(watchOS, unavailable)
    public static var production: AppStorageProfile {
        AppStorageProfile(
            applicationSupportDirectory: userApplicationSupportDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true),
            preferences: UserDefaults.standard,
            isEphemeral: false,
            systemTrash: SystemTrash(),
            widgetSnapshotURL: WidgetEnvironment.main?.snapshotURL,
            keychainService: keychainService(bundleIdentifier)
        )
    }

    /// An iOS or watchOS build's storage, in its App Group's container and preferences, which its extensions can share;
    /// `nil` when the build isn't entitled to the group.
    public static func appGroup(_ identifier: String, systemTrash: (any FileTrashing)?) -> AppStorageProfile? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier),
              let preferences = UserDefaults(suiteName: identifier) else {
            return nil
        }
        return AppStorageProfile(
            applicationSupportDirectory: container.appendingPathComponent("Library/Application Support", isDirectory: true),
            preferences: preferences,
            isEphemeral: false,
            keepsRecentlyDeleted: true,
            systemTrash: systemTrash,
            widgetSnapshotURL: WidgetSnapshotFile.url(inContainer: container),
            keychainService: keychainService(bundleIdentifier)
        )
    }

    private static func keychainService(_ name: String) -> String {
        name + ".notes-keys"
    }

    // An unbundled run (`swift run`) is never a release build, so it shares the dev build's data instead.
    private static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "com.afollestad.markneat.debug"
    }

    /// A unique temporary root and preferences in memory per call, so tests can run in parallel without sharing state.
    /// Pair every call with `cleanUp()`.
    public static func test(identifier: UUID = UUID()) -> AppStorageProfile {
        let profileID = "\(ProcessInfo.processInfo.processIdentifier)-\(identifier.uuidString.lowercased())"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkneatTests", isDirectory: true)
            .appendingPathComponent(profileID, isDirectory: true)
        return AppStorageProfile(
            applicationSupportDirectory: directory,
            preferences: MemoryPreferences(),
            isEphemeral: true,
            widgetSnapshotURL: directory.appendingPathComponent("widgets.json")
        )
    }

    #if DEBUG
    /// Another "Mac" on this one, for trying sync (`DEVELOPMENT.md`, iCloud): its own folder and preferences suite beside
    /// the build's, so it syncs as a device of its own. Two copies over one profile would share what each last synced
    /// (`Sync/`), each taking the other's changes as its own.
    @available(watchOS, unavailable)
    public static func device(_ number: Int) -> AppStorageProfile {
        let name = deviceName(number)
        guard let preferences = UserDefaults(suiteName: name) else {
            fatalError("Couldn't open the preferences suite \(name).")
        }
        return AppStorageProfile(
            applicationSupportDirectory: userApplicationSupportDirectory.appendingPathComponent(name, isDirectory: true),
            preferences: preferences,
            isEphemeral: false,
            systemTrash: SystemTrash(),
            keychainService: keychainService(name)
        )
    }

    /// Device `number`'s folder and preferences suite: the bundle ID's, suffixed.
    private static func deviceName(_ number: Int) -> String {
        "\(bundleIdentifier).device-\(number)"
    }

    /// Demo mode's storage (`DemoLaunch`): preferences in memory, and one fixed temporary root, wiped at every demo
    /// launch rather than at quit, since the screenshot scripts end each launch with a signal that skips termination.
    public static func demo() -> AppStorageProfile {
        let profile = AppStorageProfile(
            applicationSupportDirectory: FileManager.default.temporaryDirectory.appendingPathComponent("MarkneatDemo", isDirectory: true),
            preferences: MemoryPreferences(),
            isEphemeral: true
        )
        profile.cleanUp()
        return profile
    }
    #endif

    /// Removes an ephemeral profile's directory; its preferences live only in memory. A no-op for production storage.
    public func cleanUp() {
        guard isEphemeral else {
            return
        }
        try? FileManager.default.removeItem(at: applicationSupportDirectory)
    }

    /// The iCloud workspaces' folders, one per workspace (`InternalWorkspaceRegistry`).
    public var workspacesDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Workspaces", isDirectory: true)
    }

    /// The list of iCloud workspaces and which was used last.
    public var workspaceRegistryURL: URL {
        applicationSupportDirectory.appendingPathComponent("workspaces.json")
    }

    /// The account's notes password, as its devices share it (`NotesLockStore`).
    public var notesLockURL: URL {
        applicationSupportDirectory.appendingPathComponent("notes-lock.json")
    }

    /// What this Mac remembers per workspace: selection, expanded folders, auto-named files (`WorkspaceStateStore`).
    public var workspaceStateURL: URL {
        applicationSupportDirectory.appendingPathComponent("workspace-state.json")
    }

    /// The windows open at quit, which the next launch reopens (`RestoreSetStore`).
    public var restoreSetURL: URL {
        applicationSupportDirectory.appendingPathComponent("restore.json")
    }

    /// Folders opened lately, for Open Recent (`RecentWorkspacesStore`).
    public var recentWorkspacesURL: URL {
        applicationSupportDirectory.appendingPathComponent("recent-workspaces.json")
    }

    /// The sidebar's summaries from the model (`SummaryStore`).
    public var summariesURL: URL {
        applicationSupportDirectory.appendingPathComponent("summaries.json")
    }

    /// Each workspace's tags (`WorkspaceTagIndex`), a file per workspace.
    public var tagIndexesDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Tags", isDirectory: true)
    }

    /// `workspace`'s file in `tagIndexesDirectory`, named by a digest of its key, so the folder names no path.
    public func tagIndexURL(for workspace: WorkspaceRef) -> URL {
        tagIndexesDirectory.appendingPathComponent(SummaryInput.digest(of: WorkspaceStateStore.key(for: workspace)) + ".json")
    }

    /// Sketches not finished as the app went to the background (`SketchDrafts`).
    public var sketchDraftsDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Sketch Drafts", isDirectory: true)
    }

    /// Staged updates, their metadata, and the install helper's scripts and logs (`DefaultAppUpdateStager`). The dev
    /// build's Application Support folder is its own, so its updates never mix with the release build's.
    public var updatesDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Updates", isDirectory: true)
    }

    /// What iCloud sync keeps on this Mac: per account, what each record last synced as, and the backup taken before
    /// its first sync (`WorkspaceSync`).
    public var syncDirectory: URL {
        applicationSupportDirectory.appendingPathComponent("Sync", isDirectory: true)
    }

    /// Where deletions go: the real Trash on the Mac, Recently Deleted for an App Group's storage, and a folder of the
    /// profile's own for ephemeral profiles, whose deletions would otherwise fill the developer's Trash.
    public var trash: any FileTrashing {
        if isEphemeral {
            DirectoryTrash(directory: trashDirectory)
        } else if !keepsRecentlyDeleted, let systemTrash {
            systemTrash
        } else {
            recentlyDeleted
        }
    }

    /// Where `trash` keeps what's deleted, but for the system's.
    public var trashDirectory: URL {
        applicationSupportDirectory.appendingPathComponent(isEphemeral ? "Trash" : "Recently Deleted", isDirectory: true)
    }

    /// Recently Deleted, for a profile that keeps one; outside `workspacesDirectory`, so sync never lists it.
    public var recentlyDeleted: RecentlyDeletedTrash {
        RecentlyDeletedTrash(
            directory: applicationSupportDirectory.appendingPathComponent("Recently Deleted", isDirectory: true),
            ownRoot: applicationSupportDirectory,
            provider: systemTrash
        )
    }

    private static var userApplicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }
}
