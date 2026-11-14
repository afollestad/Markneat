import MarkneatKit
import SwiftUI

/// The Settings window's content. Wide windows list the pages on the side; narrow ones switch to a scrolling chip
/// strip so every page stays reachable.
struct SettingsScreen: View {
    private static let sidebarLayoutMinimumWidth: CGFloat = 640
    private static let sidebarWidth: CGFloat = 180

    @Bindable var model: SettingsModel
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        // Read above the GeometryReader, whose closure re-runs on every frame of a resize.
        let page = model.page
        GeometryReader { proxy in
            if proxy.size.width >= Self.sidebarLayoutMinimumWidth {
                HStack(spacing: 0) {
                    SettingsSideList(selection: $model.page)
                        .frame(width: Self.sidebarWidth)
                    Divider()
                    SettingsDetail(model: model)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsScreenCompactNavigation(selection: page) { model.page = $0 }
                        .equatable()
                        .padding(.top, 16)
                        .padding(.bottom, 4)
                    SettingsDetail(model: model)
                }
            }
        }
        .onChange(of: activeState, initial: true) { _, state in
            if state == .key {
                model.refreshDefaultApp()
            }
        }
    }
}

private struct SettingsSideList: View {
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
        // The sidebar style backs the list with behind-window vibrancy, which shows the desktop through it here.
        .scrollContentBackground(.hidden)
    }
}

private struct SettingsDetail: View {
    let model: SettingsModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
                SettingsPageHeader(page: model.page)
                switch model.page {
                case .appearance:
                    AppearanceSettingsPage(model: model)
                case .editing:
                    EditingSettingsPage(model: model)
                case .general:
                    GeneralSettingsPage(model: model)
                case .iCloud:
                    ICloudSettingsPage(model: model.iCloud)
                case .updates:
                    UpdatesSettingsPage(model: model)
                }
            }
            .padding(SettingsScreenLayout.settingsContentInset)
            // Fills the pane so the trailing inset matches the leading one; a width cap strands a gap on wide windows.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A page's title and what it's for.
private struct SettingsPageHeader: View {
    let page: SettingsPage

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(page.title)
                .font(.largeTitle.weight(.semibold))
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Text(page.description)
                .foregroundStyle(.secondary)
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
                            .buttonStyle(SettingsChipStyle(isSelected: page == selection))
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

private struct SettingsChipStyle: ButtonStyle {
    let isSelected: Bool
    @Environment(\.appAccent) private var accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(
                isSelected ? Color(nsColor: accent).opacity(0.22) : Color.secondary.opacity(configuration.isPressed ? 0.2 : 0.1)
            ))
            .foregroundStyle(isSelected ? Color(nsColor: accent) : Color.primary)
    }
}
