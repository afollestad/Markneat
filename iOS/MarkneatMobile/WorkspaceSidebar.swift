import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The workspace's folders and files, in the Mac sidebar's rows.
struct WorkspaceSidebar: View {
    @Bindable var model: WorkspaceWindowModel
    let settings: SettingsPresenter
    @Binding var isSearchPresented: Bool
    var isSearchFocused: FocusState<Bool>.Binding
    @State private var showsRecentlyDeleted = false

    var body: some View {
        Group {
            if model.searchQuery.isEmpty {
                FileList(model: model)
            } else {
                SidebarSearchResults(model: model)
            }
        }
        .searchable(text: $model.searchQuery, isPresented: $isSearchPresented, prompt: "Search Workspace")
        .searchFocused(isSearchFocused)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .safeAreaBar(edge: .top, spacing: 0) {
            if !model.tagFilters.isEmpty {
                SidebarFilterChips(model: model)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .navigationTitle(model.name)
        // Leading, beside the buttons: an iPad sidebar's title is otherwise inline, which iOS centers.
        .toolbarTitleDisplayMode(.inlineLarge)
        .sheet(isPresented: $showsRecentlyDeleted) {
            RecentlyDeletedScreen(services: model.services)
        }
        .sheet(item: Binding { model.tagEditorPath.map(TagEditorNote.init) } set: { model.tagEditorPath = $0?.path }) { note in
            ScrollView {
                SidebarNoteTags(path: note.path, model: model, isCompact: false)
            }
            .presentationDetents([.medium, .large])
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                TagFilterButton(model: model)
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    // Beside the highlighted note: on iPhone, going back clears it while its file stays open, whose
                    // folder `targetFolder` would choose out of sight.
                    SidebarCreateMenu(folder: model.selectedNote.map(WorkspacePaths.parent(of:)) ?? "", model: model)
                } label: {
                    Label("New", systemImage: "plus")
                }
                .disabled(model.root == nil)
            }
            // The Mac's sidebar footer.
            ToolbarItem(placement: .bottomBar) {
                Menu {
                    WorkspacesMenuItems(model: model)
                    Divider()
                    Button("Recently Deleted", systemImage: "trash") { showsRecentlyDeleted = true }
                } label: {
                    Label("iCloud Workspaces", systemImage: "icloud")
                }
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            if SidebarSyncStatus.isShown(in: model) {
                ToolbarItem(placement: .bottomBar) {
                    let sync = model.services.iCloud
                    Button {
                        settings.open(.iCloud)
                    } label: {
                        // On the label's image: a toolbar drops a symbol effect set on the button.
                        SidebarSyncStatus.image(for: sync)
                    }
                    .accessibilityLabel("iCloud Sync")
                    .accessibilityShowsLargeContentViewer {
                        Label("iCloud Sync", systemImage: SidebarSyncStatus.symbol(for: sync))
                    }
                    .tooltipOnly(SidebarSyncStatus.description(of: sync))
                    .accessibilityValue(SidebarSyncStatus.description(of: sync))
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Menu {
                    OpenMenuItems(model: model)
                } label: {
                    Label("Open", systemImage: "folder")
                }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Settings", systemImage: "gearshape") { settings.open() }
            }
        }
    }
}

/// The Mac's tag filter button (`SidebarTagFilterButton`), in a toolbar's style.
private struct TagFilterButton: View {
    @Bindable var model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        let isFiltering = !model.tagFilters.isEmpty
        Button("Filter by Tags", systemImage: "line.3.horizontal.decrease") {
            model.showsTagPicker.toggle()
        }
        .tint(isFiltering ? Color(accent) : nil)
        .accessibilityValue(isFiltering ? model.tagFilters.joined(separator: ", ") : "Off")
        .popover(isPresented: $model.showsTagPicker) {
            SidebarTagPicker(model: model)
                .tint(Color(accent))
                // Not a sheet over the whole screen for a few tags.
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The files, or with tags filtered by, the notes carrying them all, flat.
private struct FileList: View {
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        // Only notes select: in a compact split, a selection pushes the editor, which a folder or another file has none of.
        List(selection: Binding(get: { model.selectedNote }, set: { model.select($0) })) {
            if model.tagFilters.isEmpty {
                PinnedSections(filtered: false, model: model) {
                    FolderContents(folder: "", depth: 0, model: model)
                }
            } else {
                PinnedSections(filtered: true, model: model) {
                    ForEach(model.filteredFiles(pinned: false)) { node in
                        FileRow(node: node, depth: 0, folder: WorkspacePaths.parent(of: node.relativePath), model: model)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // A list of its own for the files and each set of notes the tag filters list, starting at the top: a shared one
        // keeps the offset of the one before, and `scrollTo`, which reaches rows only, leaves the Pinned header above.
        .id(model.tagFilterKeys)
        // The open note's fill, and the keyboard's focus ring around it: opaque, so the two meet without a seam.
        .tint(Color(accent).mix(with: Color(.systemBackground), by: 0.75))
        .overlay {
            if model.tagFilters.isEmpty {
                SidebarEmptyStates(model: model)
            } else {
                SidebarFilteredEmptyStates(model: model)
            }
        }
    }
}

/// The Mac's `SidebarPinnedSections`, with this app's rows.
private struct PinnedSections<Rest: View>: View {
    let filtered: Bool
    let model: WorkspaceWindowModel
    @ViewBuilder let rest: Rest

    var body: some View {
        let pinned = filtered ? model.filteredFiles(pinned: true) : model.pinnedFiles()
        let hasRest = !(filtered ? model.filteredFiles(pinned: false) : model.children(of: "")).isEmpty
        if pinned.isEmpty {
            rest
        } else {
            Section("Pinned") {
                ForEach(pinned) { node in
                    FileRow(node: node, depth: 0, folder: WorkspacePaths.parent(of: node.relativePath), model: model)
                }
            }
            if hasRest {
                Section("Notes") {
                    rest
                }
            }
        }
    }
}

private struct FolderContents: View {
    let folder: String
    let depth: Int
    let model: WorkspaceWindowModel

    var body: some View {
        ForEach(model.children(of: folder)) { node in
            switch node.kind {
            case .folder:
                let isExpanded = node.isExpandable && model.isExpanded(node.relativePath)
                FolderRow(node: node, depth: depth, isExpanded: isExpanded, model: model)
                if isExpanded {
                    FolderContents(folder: node.relativePath, depth: depth + 1, model: model)
                }
            case .markdown, .other:
                FileRow(node: node, depth: depth, folder: nil, model: model)
            }
        }
    }
}

private struct FolderRow: View, Equatable {
    let node: FileTreeNode
    let depth: Int
    let isExpanded: Bool
    let model: WorkspaceWindowModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func == (lhs: FolderRow, rhs: FolderRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.isExpanded == rhs.isExpanded && lhs.model === rhs.model
    }

    var body: some View {
        HStack(spacing: SidebarRowMetrics.iconSpacing) {
            SidebarFolderToggle(isExpanded: isExpanded, toggle: toggle)
                .disabled(!node.isExpandable)
            RowName(node: node, model: model)
            Spacer(minLength: SidebarRowMetrics.trailingGap)
        }
        .sidebarIndent(atDepth: depth)
        .listRowInsets(.leading, iconInset)
        .contentShape(Rectangle())
        .onTapGesture {
            // A tap in the folder's own rename field reaches the row too.
            if model.renaming != node.relativePath {
                toggle()
            }
        }
        // One element named for the folder, as the toggle alone says only "Expand folder"; a rename's field stays reachable.
        .accessibilityElement(children: model.renaming == node.relativePath ? .contain : .ignore)
        .accessibilityLabel(node.name)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .contextMenu {
            SidebarItemMenu(node: node, folder: node.relativePath, model: model)
        }
        .itemSwipeActions(node.relativePath, model: model)
        .modifier(TrashConfirmation(path: node.relativePath, model: model))
    }

    private func toggle() {
        guard node.isExpandable else {
            return
        }
        model.setExpanded(!isExpanded, folder: node.relativePath, animation: SidebarFolderToggle.animation(reducesMotion: reduceMotion))
    }
}

private struct FileRow: View, Equatable {
    let node: FileTreeNode
    let depth: Int
    /// The folder it's in, shown where the list is flat.
    let folder: String?
    let model: WorkspaceWindowModel

    static func == (lhs: FileRow, rhs: FileRow) -> Bool {
        lhs.node == rhs.node && lhs.depth == rhs.depth && lhs.folder == rhs.folder && lhs.model === rhs.model
    }

    var body: some View {
        let summary = model.summary(for: node)
        let tags = model.tags(for: node)
        SidebarFileRowContent(node: node, summary: summary, tags: tags, mark: model.sharedMark(for: node), folder: folder) {
            RowName(node: node, model: model)
        }
        .sidebarIndent(atDepth: depth)
        .listRowInsets(.leading, iconInset)
        .modifier(OpenNoteText(isOpen: model.selectedNote == node.relativePath))
        .tag(node.relativePath)
        .selectionDisabled(node.kind != .markdown)
        .task(id: node) {
            if let summary {
                await model.watch(summary)
            }
        }
        .modifier(FileMenu(node: node, summary: summary, tags: tags, model: model))
        .itemSwipeActions(node.relativePath, model: model)
        .modifier(TrashConfirmation(path: node.relativePath, model: model))
        .pinSwipeAction(node, model: model)
    }
}

/// The open note's text, which the system turns white for its selection: the label colors, as on the lighter fill
/// (`WorkspaceSidebar`'s tint).
private struct OpenNoteText: ViewModifier {
    let isOpen: Bool

    func body(content: Content) -> some View {
        if isOpen {
            content
                .environment(\.backgroundProminence, .standard)
                .foregroundStyle(Color(.label), Color(.secondaryLabel), Color(.tertiaryLabel))
        } else {
            content
        }
    }
}

/// A file's commands, previewing a note's whole name, summary, and tags, which the row may cut short.
private struct FileMenu: ViewModifier {
    let node: FileTreeNode
    let summary: FileSummary?
    let tags: FileTags?
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    func body(content: Content) -> some View {
        let menu = SidebarItemMenu(node: node, folder: WorkspacePaths.parent(of: node.relativePath), model: model)
        if node.kind == .markdown {
            content.contextMenu {
                menu
            } preview: {
                SidebarRowPreview(content: SidebarRowPreviewContent(name: node.name, summary: summary, tags: tags), accent: accent)
            }
        } else {
            content.contextMenu { menu }
        }
    }
}

/// The window's question about sending a row to the Trash (`WorkspacePresentations`), pointing at the row.
private struct TrashConfirmation: ViewModifier {
    let path: String
    let model: WorkspaceWindowModel

    func body(content: Content) -> some View {
        let question = model.confirmation == .moveToTrash(path) ? model.trashQuestion(path) : nil
        content.confirmationDialog(
            question?.title ?? "",
            isPresented: Binding(get: { question != nil }, set: { if !$0, question != nil { model.confirmation = nil } }),
            titleVisibility: .visible,
            presenting: question
        ) { question in
            Button(question.action, role: .destructive) {
                Task { await model.moveToTrash(path) }
            }
            Button("Cancel", role: .cancel) { model.cancelConfirmation() }
        } message: { question in
            Text(question.message)
        }
    }
}

private struct RowName: View {
    let node: FileTreeNode
    let model: WorkspaceWindowModel

    var body: some View {
        if model.renaming == node.relativePath {
            RenameField(path: node.relativePath, rename: RenameDraft(node: node), model: model)
                .id(model.renameSession)
        } else {
            Text(node.name)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

/// Mounted fresh for each rename (`WorkspaceWindowModel.renameSession`); reports the rename's end once, however it ends.
private struct RenameField: View {
    let path: String
    let model: WorkspaceWindowModel
    private let session: Int
    private let rename: RenameDraft
    @State private var draft: String
    @State private var hasEnded = false
    @FocusState private var isFocused: Bool
    @Environment(\.appAccent) private var accent

    init(path: String, rename: RenameDraft, model: WorkspaceWindowModel) {
        self.path = path
        self.model = model
        self.rename = rename
        session = model.renameSession
        _draft = State(initialValue: rename.stem)
    }

    var body: some View {
        StemLayout {
            field
            Text(verbatim: rename.suffix)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        // Past the name, a tap would otherwise select the row and open the note.
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }

    private var field: some View {
        TextField("Name", text: $draft)
            // The caret in the accent, not the list's lighter tint, which the open note's fill is.
            .tint(Color(accent))
            .focused($isFocused)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.done)
            .onSubmit(commit)
            .onKeyPress(.escape) {
                end(with: nil)
                return .handled
            }
            .onChange(of: isFocused) { _, isFocused in
                if !isFocused {
                    commit()
                }
            }
            .onAppear { isFocused = true }
            // A field that goes mid-edit keeps what was typed, as tapping away does.
            .onDisappear(perform: commit)
    }

    private func commit() {
        end(with: rename.name(draft))
    }

    private func end(with name: String?) {
        guard !hasEnded else {
            return
        }
        hasEnded = true
        Task { await model.endRename(path, to: name, session: session) }
    }
}

/// A field at its text's width, up to what the extension after it leaves of the row's.
private struct StemLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(
            width: proposal.width ?? sizes.map(\.width).reduce(0, +),
            height: sizes.map(\.height).max() ?? 0
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let field = subviews.first, let suffix = subviews.last, subviews.count == 2 else {
            return
        }
        let suffixWidth = suffix.sizeThatFits(.unspecified).width
        let fieldWidth = max(0, min(field.sizeThatFits(.unspecified).width, bounds.width - suffixWidth))
        field.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: fieldWidth, height: nil))
        suffix.place(at: CGPoint(x: bounds.minX + fieldWidth, y: bounds.midY), anchor: .leading, proposal: .unspecified)
    }
}

/// Starts a row's icon under the search field's magnifying glass: the list's cells, and the open note's fill, already
/// start at the field's edge.
private let iconInset: CGFloat = 11

extension View {
    fileprivate func pinSwipeAction(_ node: FileTreeNode, model: WorkspaceWindowModel) -> some View {
        swipeActions(edge: .leading) {
            if node.kind == .markdown {
                let isPinned = model.isPinned(node.relativePath)
                Button {
                    model.setPinned(!isPinned, node.relativePath)
                } label: {
                    Label(model.pinTitle(for: node.relativePath), systemImage: isPinned ? "pin.slash" : "pin")
                }
                .tint(.orange)
            }
        }
    }

    /// Delete isn't `.destructive`: that role animates the row away before the question it asks is answered.
    fileprivate func itemSwipeActions(_ path: String, model: WorkspaceWindowModel) -> some View {
        swipeActions {
            Button {
                model.confirmMoveToTrash(path)
            } label: {
                Label(model.trashTitle(for: path), systemImage: "trash")
            }
            .tint(.red)
            Button {
                model.beginRename(path)
            } label: {
                Label(MenuCommand.rename.title, systemImage: "pencil")
            }
            // Not the list's lighter tint, under the white label.
            .tint(.gray)
        }
    }
}

/// The note whose tags Tags… shows, which a sheet keeps as it goes away.
private struct TagEditorNote: Identifiable {
    let path: String

    var id: String {
        path
    }
}
