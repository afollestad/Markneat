import MarkneatKit
import SwiftUI

/// A workspace window: the sidebar of its files, and the open file beside it. Titled with the open file's front matter
/// title or its name, with the workspace's as subtitle, and the file as the window's represented URL, which gives the
/// title its proxy icon.
struct WorkspaceWindow: View {
    @State private var model: WorkspaceWindowModel

    init(workspace: WorkspaceRef, services: AppServices) {
        _model = State(initialValue: WorkspaceWindowModel(workspace: workspace, services: services))
    }

    /// A window over a model already made, as tests render one.
    init(model: WorkspaceWindowModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        presentations(
            NavigationSplitView(columnVisibility: $model.columnVisibility) {
                SidebarView(model: model)
                    .navigationSplitViewColumnWidth(min: 180, ideal: 240, max: 420)
                    .toolbar { NewFileToolbarButton(model: model) }
            } detail: {
                DocumentPane(model: model)
                    .inspector(isPresented: $model.showsOutline) {
                        OutlinePane(model: model)
                            .inspectorColumnWidth(min: 180, ideal: 230, max: 380)
                    }
            }
        )
        .overlay(alignment: .top) {
            if model.showsQuickOpen {
                ZStack(alignment: .top) {
                    // A click anywhere else closes it.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.closeQuickOpen() }
                    QuickOpenPanel(model: model)
                        .padding(.top, 48)
                }
            }
        }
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
            FormattingToolbar(model: model)
            OutlineToolbarButton(model: model)
            if model.services.sharesNotes {
                ShareToolbarButton(model: model)
            }
            SettingsToolbarButton(settings: model.services.settingsWindow)
        }
        // Over a pane without a scroll view, macOS otherwise draws an opaque band that mismatches the content.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .frame(minWidth: 640, minHeight: 420)
        .onAppear { model.activate() }
        .onDisappear { Task { await model.deactivate() } }
    }

    /// Sheets, confirmations, and alerts, lifted out of `body` for the type-checker.
    private func presentations<Content: View>(_ content: Content) -> some View {
        content
            .sheet(item: $model.sheet) { sheet in
                WorkspaceNameSheet(sheet: sheet, model: model)
            }
            .confirmationDialog(
                confirmationTitle,
                isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.confirmation = nil } }),
                presenting: model.confirmation
            ) { confirmation in
                WorkspaceConfirmationActions(confirmation: confirmation, model: model)
            } message: { confirmation in
                Text(confirmationMessage(confirmation))
            }
            .sheet(isPresented: Binding(get: { model.showsExportProgress }, set: { if !$0 { model.cancelExport() } })) {
                PrintProgressSheet(model: model)
            }
            // Dismissed only by its Cancel: one closing as its move ends mustn't cancel the next, still to show.
            .sheet(isPresented: Binding(
                get: { model.showsFolderTransfer },
                set: { if !$0, model.folderTransfer != nil { model.cancelFolderTransfer() } }
            )) {
                FolderTransferSheet(model: model)
            }
            // Dismissed only by its Cancel: one closing as its import ends mustn't cancel the next, still to show.
            .sheet(isPresented: Binding(get: { model.imageImport != nil }, set: { if !$0, model.imageImport != nil { model.cancelImageImport() } })) {
                ImageImportSheet(model: model)
            }
            .alert(
                model.error?.title ?? "",
                isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } }),
                presenting: model.error
            ) { _ in
                Button("OK") {}
            } message: { error in
                Text(error.message)
            }
    }

    private var confirmationTitle: String {
        switch model.confirmation {
        case .deleteICloudWorkspace(let id):
            "Delete “\(model.iCloudWorkspaces.first { $0.id == id }?.name ?? "")”?"
        case .discardUnsavedEdits(let file, _, _):
            "“\((file as NSString).lastPathComponent)” Couldn't Be Saved"
        case .moveToTrash(let path):
            model.trashStopsSharing(path)?.message ?? "Move “\((path as NSString).lastPathComponent)” to the Trash?"
        case .openLink(let url):
            "Open “\(url.absoluteString)”?"
        case nil:
            ""
        }
    }

    private func confirmationMessage(_ confirmation: WorkspaceConfirmation) -> String {
        switch confirmation {
        case .deleteICloudWorkspace:
            "Its folder and every file in it move to the Trash."
        case .discardUnsavedEdits:
            model.unsavedReason
        case .moveToTrash(let path):
            if let stopsSharing = model.trashStopsSharing(path) {
                stopsSharing.detail
            } else if let node = model.node(at: path), node.kind == .folder, !node.isSymbolicLink {
                // Trashing a link to a folder takes only the link.
                "It and everything in it move to the Trash. You can undo this."
            } else {
                "You can undo this."
            }
        case .openLink:
            "This link opens another app."
        }
    }
}

private struct WorkspaceConfirmationActions: View {
    let confirmation: WorkspaceConfirmation
    let model: WorkspaceWindowModel

    var body: some View {
        switch confirmation {
        case .deleteICloudWorkspace(let id):
            Button("Delete", role: .destructive) { Task { await model.deleteICloudWorkspace(id) } }
        case .discardUnsavedEdits(_, let next, let trashing):
            Button("Discard Changes", role: .destructive) {
                Task { await model.discardUnsavedEdits(then: next, trashing: trashing) }
            }
        case .moveToTrash(let path):
            Button(model.trashStopsSharing(path) == nil ? "Move to Trash" : "Stop Sharing", role: .destructive) {
                Task { await model.moveToTrash(path) }
            }
        case .openLink(let url):
            Button("Open") { model.confirmOpenLink(url) }
        }
        Button("Cancel", role: .cancel) { model.cancelConfirmation() }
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

/// A print or PDF laying itself out, once that has taken a moment (a long document, slow web images), which can be stopped.
struct PrintProgressSheet: View {
    let model: WorkspaceWindowModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Preparing Pages…")
                .font(.headline)
            ProgressView(value: model.shownExportProgress)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelExport() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

/// Images pasted, dropped, or inserted, copying beside the file, once that has taken a moment (a large file, one a
/// cloud provider has to download first), which can be stopped.
struct ImageImportSheet: View {
    let model: WorkspaceWindowModel

    var body: some View {
        let progress = model.shownImageImport
        VStack(alignment: .leading, spacing: 12) {
            Text(progress?.count == 1 ? "Copying Image…" : "Copying Images…")
                .font(.headline)
            ProgressView(value: progress?.fraction ?? 0)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelImageImport() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 320)
    }
}

/// A folder copying into a new iCloud workspace, or a workspace out to a folder, or a sidebar item moving or copying,
/// which can be stopped until a move or copy has gone too far to (its links following it).
struct FolderTransferSheet: View {
    let model: WorkspaceWindowModel

    var body: some View {
        let transfer = model.shownFolderTransfer
        VStack(alignment: .leading, spacing: 12) {
            Text(Self.title(of: transfer))
                .font(.headline)
            ProgressView(value: transfer?.fraction ?? 0)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelFolderTransfer() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(transfer?.isCancellable == false)
            }
        }
        .padding(20)
        .frame(width: 320)
    }

    private static func title(of transfer: FolderTransferProgress?) -> String {
        let name = transfer?.name ?? ""
        return switch transfer?.direction {
        case .exporting: "Exporting “\(name)”…"
        case .moving: transfer?.isFollowingLinks == true ? "Updating Links to “\(name)”…" : "Moving “\(name)”…"
        case .copying: "Copying “\(name)”…"
        case .importing, nil: "Importing “\(name)”…"
        }
    }
}
