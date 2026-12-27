import CloudKit
import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import SwiftUI
import UIKit

@main
struct MarkneatMobileApp: App {
    @UIApplicationDelegateAdaptor(MobileAppDelegate.self) private var delegate

    var body: some Scene {
        // iOS restores each scene with its workspace.
        WindowGroup(for: WorkspaceRef.self) { $workspace in
            if let mobile = MobileServices.shared {
                WorkspaceScene(workspace: $workspace, services: mobile.services, editor: mobile.editor)
            }
        }
        .commands {
            EditorMenus()
        }
    }
}

final class MobileAppDelegate: NSObject, UIApplicationDelegate {
    /// Sync starts with the app, not a scene: a push launches it in the background with none, and CloudKit's sync engine
    /// takes the push only once it runs. Every launch starts with files unfollowed: a push launch connects its scene
    /// without posting `didEnterBackground`, and reports the same `applicationState` as a foreground one, whose
    /// `willEnterForeground` (`MobileServices`) follows them again.
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        guard let services = MobileServices.shared?.services else {
            return true
        }
        if services.iCloud.isAvailable {
            application.registerForRemoteNotifications()
        }
        services.iCloud.start()
        services.lifecycle.stopFollowingFiles()
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = MobileSceneDelegate.self
        return configuration
    }
}

/// Takes the share links the person opens; iOS hands one over only to an app whose Info.plist sets `CKSharingSupported`.
final class MobileSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// A link that launches the app, or opens a scene for itself, comes with the scene.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        if let metadata = options.cloudKitShareMetadata {
            receive(metadata)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        receive(metadata)
    }

    private func receive(_ metadata: CKShare.Metadata) {
        guard let mobile = MobileServices.shared, let invitation = mobile.services.iCloud.invitation(for: metadata) else {
            return
        }
        Task {
            await mobile.services.router.receive(invitation, system: mobile.editor.system)
        }
    }
}

/// A scene's workspace: the router opens others beside it on iPad, and in its place on iPhone, which has one scene.
private struct WorkspaceScene: View {
    @Binding var workspace: WorkspaceRef?
    let services: AppServices
    let editor: EditorServices
    /// Whether `workspace` was checked against the workspaces there are, before a screen shows it.
    @State private var isChecked = false
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if isChecked, let workspace {
                WorkspaceScreen(workspace: workspace, services: services, editor: editor)
                    .id(workspace)
            } else {
                Color.clear
                    .onAppear(perform: check)
            }
        }
        .background { WindowTheme(theme: services.settings.settings.theme) }
        // Any open scene takes a link, as the router picks its window: otherwise iPadOS opens a new scene for each.
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onOpenURL { services.router.openLink($0) }
        // The scene in front opens what the router asks for.
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                // First, or a link followed before then asks for a second window on the workspace this scene takes.
                check()
                attachOpener()
                #if DEBUG
                DemoLaunch.current?.markShown(in: services)
                #endif
            }
        }
    }

    private func check() {
        // Launched by a push before the device's first unlock, which workspace to show isn't known yet.
        guard !isChecked, services.readAgain() || scenePhase == .active else {
            return
        }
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
                // Immediate: with no sketch open, the workspace opens at once.
                Task.immediate {
                    // Not looked up by the workspace shown, whose folder may have moved since.
                    for model in services.windows.models {
                        await (model as? WorkspaceWindowModel)?.finishSketch()
                    }
                    binding.wrappedValue = workspace
                }
            }
        }
    }
}

/// Sets the theme on the window, not through `preferredColorScheme`: a sheet open as that turns back to `nil` stays in
/// the old scheme until it closes.
private struct WindowTheme: UIViewRepresentable {
    let theme: AppTheme

    func makeUIView(context: Context) -> ThemedView {
        ThemedView()
    }

    func updateUIView(_ view: ThemedView, context: Context) {
        view.style = switch theme {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    final class ThemedView: UIView {
        var style = UIUserInterfaceStyle.unspecified {
            didSet { window?.overrideUserInterfaceStyle = style }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            window?.overrideUserInterfaceStyle = style
        }
    }
}
