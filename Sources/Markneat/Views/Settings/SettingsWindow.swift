import AppKit
import MarkneatEditorCore
import MarkneatKit
import MarkneatKitMac
import SwiftUI

/// The Settings window (⌘,, or the toolbar's gear): one for the app, whatever workspace window is in front.
struct SettingsWindow: View {
    static let id = "settings"

    let mac: MacServices
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        let model = mac.services.settingsWindow
        SettingsScreen(model: model, mac: mac)
            .frame(minWidth: 420, minHeight: 360)
            .background(WindowConfigurator(representedURL: nil, isDocumentEdited: false, onWindow: Self.joinActiveSpace))
            .onAppear { model.windowOpened() }
            .onDisappear { mac.defaultApp.windowClosed() }
            .onChange(of: activeState, initial: true) { _, state in
                if state == .key {
                    mac.defaultApp.refresh()
                }
            }
    }

    /// Settings comes to whichever Space the person is in, onto a workspace window's full-screen one too (checked by
    /// hand), rather than switching to the Space it was left open in.
    static func joinActiveSpace(_ window: NSWindow) {
        window.collectionBehavior.insert(.moveToActiveSpace)
    }
}

/// The trailing toolbar gear, which opens Settings.
struct SettingsToolbarButton: ToolbarContent {
    let updates: UpdatesModel
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            SettingsGearButton(badge: updates.manager.badgeState) {
                updates.openSettingsFromToolbar()
                openWindow(id: SettingsWindow.id)
            }
        }
    }
}

/// The gear, with a dot when an update is available (accent) or ready to install (green); either opens Updates.
struct SettingsGearButton: View {
    let badge: AppUpdateBadgeState
    let action: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        Button(action: action) {
            // A `Label`, so the toolbar's overflow menu and its Icon and Text mode still name it.
            Label {
                Text("Settings")
            } icon: {
                Image(systemName: "gearshape")
                    .overlay(alignment: .topTrailing) {
                        if let color = badgeColor {
                            Circle()
                                .fill(color)
                                .frame(width: 7, height: 7)
                                // A fixed dark ring cuts the dot out of the glyph in both appearances; `.background`
                                // resolves white in light mode and reads as a halo instead.
                                .overlay(Circle().strokeBorder(Color(white: 0.12), lineWidth: 1))
                                .offset(x: 3, y: -2)
                        }
                    }
            }
        }
        .help(helpText)
        .accessibilityLabel("Settings")
        .accessibilityValue(badge.accessibilityValue)
    }

    private var badgeColor: Color? {
        switch badge {
        case .none: nil
        case .updateAvailable: Color(nsColor: accent)
        case .readyToInstall: .green
        }
    }

    private var helpText: String {
        switch badge {
        case .none: "Settings"
        case .updateAvailable: "Settings: an update is available"
        case .readyToInstall: "Settings: an update is ready to install"
        }
    }
}
