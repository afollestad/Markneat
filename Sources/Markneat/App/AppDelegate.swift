import AppKit
import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import MarkneatWidgetData
import MarkneatWidgetIntents

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mac: MacServices {
        .shared
    }

    private var services: AppServices {
        mac.services
    }

    private var powerStateObserver: (any NSObjectProtocol)?
    /// Whether Markneat should open Markdown files, asked once, at the first launch.
    private var launchQuestion: Task<Void, Never>?
    /// Share links opened before launch finished, which wait for that question.
    private var pendingInvitations: [ShareInvitation]? = []

    /// Finder, the Dock icon, and `open` hand over files and folders here, and widgets their links; before launch
    /// finishes, they also stop the last session's windows from reopening.
    func application(_ application: NSApplication, open urls: [URL]) {
        services.router.open(urls)
    }

    /// A share link the person opened; macOS hands one over only to an app whose Info.plist sets `CKSharingSupported`.
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CloudKitShareMetadata) {
        guard let invitation = services.iCloud.invitation(for: metadata) else {
            return
        }
        if pendingInvitations != nil {
            pendingInvitations?.append(invitation)
        } else {
            receive(invitation)
        }
    }

    /// Asks about `invitation` after the launch's own question, so the two never stack.
    private func receive(_ invitation: ShareInvitation) {
        Task { [services, system = mac.system, launchQuestion] in
            await launchQuestion?.value
            await services.router.receive(invitation, system: system)
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NewNoteRequests.handler = { [services] key in
            services.router.follow(.new(workspace: key))
        }
        // Sync's monitor hears the note: a Mac app isn't suspended.
        NewNoteWithTextRequests.handler = { [services] text, key throws(NoteWritingError) in
            try await services.writeNote(text, inWorkspace: key).note
        }
        followSummaryHolds()
        followThemeSetting()
    }

    /// Settings ▸ Appearance ▸ Theme, for the whole app, now and as it changes.
    private func followThemeSetting() {
        let theme = withObservationTracking {
            services.settings.settings.theme
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.followThemeSetting()
            }
        }
        let appearance: NSAppearance? = switch theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        if NSApp.appearance != appearance {
            NSApp.appearance = appearance
        }
    }

    private func followSummaryHolds() {
        services.summaries.setAppActive(NSApp.isActive)
        services.summaries.setLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
        powerStateObserver = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil) { _ in
            Task { @MainActor in
                MacServices.shared.services.summaries.setLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
            }
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        services.router.restoreWindows()
        if services.iCloud.isAvailable {
            // CloudKit pushes another Mac's changes; they're silent, so this asks the person nothing.
            NSApp.registerForRemoteNotifications()
        }
        services.iCloud.start()
        services.widgets?.start()
        services.onOrphanedEdits = { [services] session, access in
            Task { await services.lifecycle.resolveOrphaned(session, holding: access) }
        }
        let tagCaches = services.profile.tagIndexesDirectory
        // Any of these may open now, before its window loads its cache and marks it used.
        let known = services.restoreSet.windows + services.recents.folders.map(WorkspaceRef.folder)
            + services.workspaces.workspaces.map { .internal($0.id) }
        let kept = known.map(services.profile.tagIndexURL(for:))
        DispatchQueue.global(qos: .utility).async {
            WorkspaceTagIndex.pruneCaches(in: tagCaches, keeping: kept)
        }
        let defaultApp = Task {
            await DefaultAppPrompt.runIfNeeded(mac: mac)
        }
        launchQuestion = defaultApp
        let waiting = pendingInvitations ?? []
        pendingInvitations = nil
        waiting.forEach(receive)
        Task {
            // After the default-app question, so a launch never stacks two alerts.
            await defaultApp.value
            await mac.updates.start()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        services.iCloud.setActive(true)
        services.summaries.setAppActive(true)
    }

    func applicationDidResignActive(_ notification: Notification) {
        services.summaries.setAppActive(false)
    }

    func applicationWillTerminate(_ notification: Notification) {
        services.iCloud.flush()
    }

    /// Markneat keeps running with no windows, like other multi-window Mac apps; the Dock icon reopens one.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // Settings alone is a visible window, but not one onto a workspace.
        if !hasVisibleWindows || services.windows.models.isEmpty {
            services.router.reopen()
        }
        return false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        for workspace in services.workspaces.workspaces {
            let item = NSMenuItem(title: workspace.name, action: #selector(openICloudWorkspace(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = workspace.id.rawValue
            menu.addItem(item)
        }
        if !services.recents.folders.isEmpty {
            menu.addItem(.separator())
            for folder in services.recents.folders {
                let item = NSMenuItem(title: folder.url.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = folder.path
                menu.addItem(item)
            }
        }
        return menu
    }

    /// Saves everything first; quitting waits for that, and asks before losing edits that wouldn't save. Never from
    /// `applicationWillTerminate`: work behind a `Task` hop there can outlive the process.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        services.restoreSet.beginTermination()
        Task {
            let shouldQuit = await mac.prepareToQuit()
            if !shouldQuit {
                services.restoreSet.cancelTermination()
            }
            NSApp.reply(toApplicationShouldTerminate: shouldQuit)
        }
        return .terminateLater
    }

    /// The tab bar's "+" opens the Open panel: a new tab is a new workspace window.
    @objc func newWindowForTab(_ sender: Any?) {
        Task {
            await services.router.chooseAndOpen()
        }
    }

    @objc private func openICloudWorkspace(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let workspace = services.workspaces.workspace(WorkspaceID(rawValue: raw)) else {
            return
        }
        services.router.open(workspace)
    }

    @objc private func openRecent(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String, let folder = services.recents.folders.first(where: { $0.path == path }) else {
            return
        }
        services.router.open(folder)
    }
}
