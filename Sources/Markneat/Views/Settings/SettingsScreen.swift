import MarkneatAppCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The Settings window's content. Wide windows list the pages in a full-height sidebar; narrow ones switch to a
/// scrolling chip strip so every page stays reachable.
struct SettingsScreen: View {
    static let sidebarWidth: CGFloat = 180
    private static let sidebarLayoutMinimumWidth: CGFloat = 640

    @Bindable var model: SettingsModel
    let mac: MacServices

    var body: some View {
        // Read above the GeometryReader, whose closure re-runs on every frame of a resize.
        let page = model.page
        GeometryReader { proxy in
            if proxy.size.width >= Self.sidebarLayoutMinimumWidth {
                NavigationSplitView {
                    SettingsSideList(selection: $model.page)
                        .toolbar(removing: .sidebarToggle)
                        .navigationSplitViewColumnWidth(Self.sidebarWidth)
                } detail: {
                    SettingsDetail(model: model, mac: mac)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsScreenCompactNavigation(selection: page) { model.page = $0 }
                        .equatable()
                        .padding(.top, 16)
                        .padding(.bottom, 4)
                    SettingsDetail(model: model, mac: mac)
                }
            }
        }
        // The toolbar these buttons need is what gives the title its full size, level with the window's buttons.
        .toolbar { SettingsHistoryButtons(model: model) }
        .navigationTitle(page.title)
    }
}

struct SettingsSideList: View {
    @Binding var selection: SettingsPage

    var body: some View {
        List(selection: Binding(get: { Optional(selection) }, set: { if let page = $0 { selection = page } })) {
            ForEach(SettingsPage.allCases) { page in
                Label(page.title, systemImage: page.systemImage)
                    .padding(.vertical, 4)
                    .tag(page)
            }
        }
        .listStyle(.sidebar)
    }
}

struct SettingsDetail: View {
    let model: SettingsModel
    let mac: MacServices

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
                Text(model.description(of: model.page))
                    .foregroundStyle(.secondary)
                switch model.page {
                case .appearance:
                    AppearanceSettingsPage(model: model) { AppearancePreview(settings: $0, fontsGeneration: $1) }
                case .editing:
                    EditingSettingsPage(model: model)
                case .general:
                    GeneralSettingsPage(model: mac.defaultApp, settings: model)
                case .iCloud:
                    ICloudSettingsPage(model: model.iCloud)
                case .notesPassword:
                    NotesPasswordSettingsPage(notes: model.notes)
                case .updates:
                    UpdatesSettingsPage(model: mac.updates)
                }
            }
            .padding(SettingsScreenLayout.settingsContentInset)
            // Fills the pane so the trailing inset matches the leading one; a width cap strands a gap on wide windows.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The page strip for windows too narrow for the side list. It scrolls rather than clips, and scrolls the selection
/// into view, so no page is ever cut off.
struct SettingsScreenCompactNavigation: View, Equatable {
    let selection: SettingsPage
    let onSelect: (SettingsPage) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SettingsPage.allCases) { page in
                        Button(page.title) { onSelect(page) }
                            .buttonStyle(ChipStyle(isSelected: page == selection))
                            .id(page)
                            .accessibilityAddTraits(page == selection ? .isSelected : [])
                    }
                }
                .padding(.horizontal, SettingsScreenLayout.settingsContentInset)
            }
            .onChange(of: selection, initial: true) { _, page in
                proxy.scrollTo(page)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings section")
    }

    /// Excludes `onSelect`, which only writes `SettingsModel.page`; `selection` covers everything rendered.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.selection == rhs.selection
    }
}

/// Back and Forward through the pages visited, as System Settings has.
private struct SettingsHistoryButtons: ToolbarContent {
    let model: SettingsModel

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { model.goBack() } label: {
                Label("Back", systemImage: "chevron.left")
            }
            .keyboardShortcut("[")
            .disabled(model.backPages.isEmpty)
            .help("Back")
            .accessibilityLabel("Back")
            Button { model.goForward() } label: {
                Label("Forward", systemImage: "chevron.right")
            }
            .keyboardShortcut("]")
            .disabled(model.forwardPages.isEmpty)
            .help("Forward")
            .accessibilityLabel("Forward")
        }
    }
}
