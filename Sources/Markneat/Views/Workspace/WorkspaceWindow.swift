import MarkneatKit
import MarkneatUI
import SwiftUI

/// A workspace window: the sidebar of its files, and the open file beside it. Titled with the open file's front matter
/// title or its name, with the workspace's as subtitle, and the file as the window's represented URL, which gives the
/// title its proxy icon.
struct WorkspaceWindow: View {
    @State private var model: WorkspaceWindowModel
    private let mac: MacServices

    init(workspace: WorkspaceRef, mac: MacServices) {
        _model = State(initialValue: WorkspaceWindowModel(workspace: workspace, services: mac.services, editor: mac.editor))
        self.mac = mac
    }

    /// A window over a model already made, as tests render one.
    init(model: WorkspaceWindowModel, mac: MacServices) {
        _model = State(initialValue: model)
        self.mac = mac
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $model.columnVisibility) {
            SidebarView(model: model)
                .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 420)
                .toolbar { NewFileToolbarButton(model: model) }
        } detail: {
            DocumentPane(model: model)
                .inspector(isPresented: $model.showsOutline) {
                    OutlinePane(model: model) { headings, jump in
                        OutlineTable(headings: headings, jump: jump)
                    }
                    .inspectorColumnWidth(min: 180, ideal: 230, max: 380)
                }
        }
        .modifier(WorkspacePresentations(model: model))
        .modifier(QuickOpenOverlay(model: model, top: 48))
        // Stays visible: it names the open file, and the window to VoiceOver and the Window menu.
        .navigationTitle(model.title)
        .navigationSubtitle(model.openFile == nil ? "" : model.name)
        .background {
            WindowConfigurator(
                representedURL: model.document?.session?.url,
                isDocumentEdited: model.document?.session?.hasUnsavedChanges ?? false
            ) { [model] window in
                model.attach(window)
            }
        }
        #if DEBUG
        .background {
            if let demo = DemoMode.current {
                DemoWindowConfigurator(mode: demo)
            }
        }
        #endif
        .focusedSceneValue(\.workspaceWindow, model)
        .toolbar {
            FormattingToolbar(model: model, route: .responderChain(of: model, menus: mac.menuTracking))
            SourceToolbarButton(model: model)
            OutlineToolbarButton(model: model)
            ShareToolbarButton(model: model)
            SettingsToolbarButton(updates: mac.updates)
        }
        // Over a pane without a scroll view, macOS otherwise draws an opaque band that mismatches the content.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 640, minHeight: 420)
        .onAppear { model.activate() }
        .onDisappear { Task { await model.deactivate() } }
    }
}

/// New File, ahead of the sidebar's toggle and hiding with the sidebar; `.navigation` would put it in the detail pane.
private struct NewFileToolbarButton: ToolbarContent {
    let model: WorkspaceWindowModel

    var body: some ToolbarContent {
        ToolbarItem {
            Button {
                Task { await model.newFile() }
            } label: {
                Label(MenuCommand.newFile.title, systemImage: "plus")
            }
            .help(MenuCommand.newFile.title)
            .accessibilityLabel(MenuCommand.newFile.title)
            .disabled(model.root == nil)
        }
    }
}

private struct SourceToolbarButton: ToolbarContent {
    let model: WorkspaceWindowModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            SourceToggle(isOn: model.showsSource) {
                Task { await model.toggleSource() }
            }
            .disabled(model.document == nil)
        }
    }
}

/// Shows and hides the outline inspector.
private struct OutlineToolbarButton: ToolbarContent {
    let model: WorkspaceWindowModel

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button {
                model.toggleOutline()
            } label: {
                Label("Outline", systemImage: "list.bullet.indent")
            }
            .help(model.showsOutline ? MenuCommand.toggleOutline.alternateTitle ?? "" : MenuCommand.toggleOutline.title)
            .accessibilityLabel(model.showsOutline ? MenuCommand.toggleOutline.alternateTitle ?? "" : MenuCommand.toggleOutline.title)
        }
    }
}
