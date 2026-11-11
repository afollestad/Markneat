import Foundation

/// Where Markneat keeps everything it writes for itself. Every such path derives from this profile, so the test suites
/// and the dev build never touch the release build's data.
///
/// `@unchecked Sendable` because `UserDefaults` is documented thread-safe and the profile is immutable once made.
public struct AppStorageProfile: @unchecked Sendable {
    public let applicationSupportDirectory: URL
    public let settingsDefaults: UserDefaults
    public let settingsDefaultsSuiteName: String?
    /// Only ephemeral profiles may be wiped; `cleanUp()` refuses everything else.
    public let isEphemeral: Bool

    /// Scoped by bundle identifier, so "Markneat Dev" (`com.afollestad.markneat.debug`) keeps its own Application Support
    /// folder and preferences domain beside the release build's.
    public static var production: AppStorageProfile {
        // An unbundled run (`swift run`) is never a release build, so it shares the dev build's data instead.
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "com.afollestad.markneat.debug"
        return AppStorageProfile(
            applicationSupportDirectory: userApplicationSupportDirectory.appendingPathComponent(bundleIdentifier, isDirectory: true),
            settingsDefaults: .standard,
            settingsDefaultsSuiteName: nil,
            isEphemeral: false
        )
    }

    /// A unique temporary root and defaults suite per call, so tests can run in parallel without sharing state. Pair
    /// every call with `cleanUp()`.
    public static func test(identifier: UUID = UUID()) -> AppStorageProfile {
        let profileID = "\(ProcessInfo.processInfo.processIdentifier)-\(identifier.uuidString.lowercased())"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MarkneatTests", isDirectory: true)
            .appendingPathComponent(profileID, isDirectory: true)
        let suiteName = "com.afollestad.markneat.tests.\(profileID)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            fatalError("Failed to create the test UserDefaults suite: \(suiteName)")
        }
        defaults.removePersistentDomain(forName: suiteName)
        return AppStorageProfile(
            applicationSupportDirectory: directory,
            settingsDefaults: defaults,
            settingsDefaultsSuiteName: suiteName,
            isEphemeral: true
        )
    }

    /// Removes an ephemeral profile's directory and defaults suite. A no-op for production storage.
    public func cleanUp() {
        guard isEphemeral, let settingsDefaultsSuiteName else {
            return
        }
        settingsDefaults.removePersistentDomain(forName: settingsDefaultsSuiteName)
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

    /// Where deletions go: the real Trash for production, and a folder of the profile's own for ephemeral profiles,
    /// whose deletions would otherwise fill the developer's Trash.
    public var trash: any FileTrashing {
        isEphemeral ? DirectoryTrash(directory: applicationSupportDirectory.appendingPathComponent("Trash", isDirectory: true)) : SystemTrash()
    }

    private static var userApplicationSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
    }
}
