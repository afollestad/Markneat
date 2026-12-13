import MarkneatKit
import MarkneatUI
import UIKit

/// What only the iOS app has, beside the `AppServices` both apps share.
final class MobileServices {
    /// `nil` in the app hosting `MarkneatMobileTests`, which build their own over test storage: the app's would show, and
    /// could change, this device's own workspaces.
    static let shared: MobileServices? = {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            return nil
        }
        let group = "group." + (Bundle.main.bundleIdentifier ?? "")
        guard let profile = AppStorageProfile.appGroup(group) else {
            fatalError("The build isn't entitled to \(group); check iOS/MarkneatMobile's entitlements.")
        }
        return MobileServices(profile: profile)
    }()

    let services: AppServices

    init(profile: AppStorageProfile, system: any AppSystem = MobileSystem()) {
        let machine = SyncMachine(
            // Without the container, iOS's CloudKit reports `missingEntitlement`, where the Mac's `CKContainer` traps.
            isEntitled: true,
            deviceName: { UIDevice.current.name },
            // iOS doesn't share the owner's name with apps.
            personName: nil,
            monitorFactory: PresenterWorkspaceMonitor.factory
        )
        services = AppServices(
            profile: profile,
            system: system,
            machine: machine,
            // iOS installs its profiles itself, and renews them before they lapse.
            profileExpiry: { nil },
            printer: MobilePrinter(),
            editorContextMenu: { [] },
            installedFonts: InstalledFonts()
        )
        // Before any window can delete (`RecentlyDeletedTrash.purgeExpired()`).
        profile.recentlyDeleted.purgeExpired()
    }
}
