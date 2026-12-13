import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

@main
struct MarkneatMobileApp: App {
    var body: some Scene {
        // iOS restores each scene with its workspace.
        WindowGroup(for: WorkspaceRef.self) { $workspace in
            if let mobile = MobileServices.shared {
                WorkspaceScene(workspace: $workspace, services: mobile.services)
            }
        }
    }
}

/// A scene's workspace: the router opens others beside it on iPad, and in its place on iPhone, which has one scene.
private struct WorkspaceScene: View {
    @Binding var workspace: WorkspaceRef?
    let services: AppServices
    /// Whether `workspace` was checked against the workspaces there are, before a screen shows it.
    @State private var isChecked = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if isChecked, let workspace {
                WorkspaceScreen(workspace: workspace, services: services)
                    .id(workspace)
            } else {
                Color.clear
                    .onAppear(perform: check)
            }
        }
        .preferredColorScheme(Self.colorScheme(for: services.settings.settings.theme))
        // The scene in front opens what the router asks for.
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                attachOpener()
            }
        }
    }

    private static func colorScheme(for theme: AppTheme) -> ColorScheme? {
        switch theme {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    private func check() {
        guard let shown = services.router.workspace(forWindow: workspace) else {
            // A new window, with a window on every workspace already.
            services.router.openLastICloudWorkspace()
            dismissWindow()
            return
        }
        workspace = shown
        isChecked = true
    }

    private func attachOpener() {
        let binding = $workspace
        services.router.attach { [openWindow] workspace in
            if UIApplication.shared.supportsMultipleScenes {
                openWindow(value: workspace)
            } else {
                binding.wrappedValue = workspace
            }
        }
    }
}
