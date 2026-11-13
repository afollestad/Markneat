import MarkneatKit
import SwiftUI

@main
struct MarkneatApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Markneat opens and restores its own windows (`WorkspaceRouter`): SwiftUI shows none at launch, routes no
        // external event to a new window, and restores nothing, any of which would add a second window onto a workspace.
        WindowGroup(for: WorkspaceRef.self) { $workspace in
            if let workspace {
                WorkspaceWindow(workspace: workspace, services: .shared)
            }
        }
        .defaultSize(Self.defaultWindowSize)
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .commands {
            MarkneatCommands(services: .shared)
        }
        Window("Settings", id: SettingsWindow.id) {
            SettingsWindow(services: .shared)
        }
        .defaultSize(width: 760, height: 620)
        // Opened from ⌘, or the toolbar's gear: never at launch, nor for a file Finder hands over, and not from a
        // Window menu item of its own.
        .defaultLaunchBehavior(.suppressed)
        .handlesExternalEvents(matching: [])
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }

    private static var defaultWindowSize: CGSize {
        #if DEBUG
        if DemoMode.current != nil {
            return DemoMode.windowSize
        }
        #endif
        return CGSize(width: 1100, height: 760)
    }
}
