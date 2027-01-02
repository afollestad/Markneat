import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// Where the browser's navigation goes.
enum BrowserPlace: Hashable {
    case folder(String)
    case note(String)
    case tags
    case workspaces
    case recentlyDeleted
    case settings
    case notesPassword
    case licenses
}

/// A workspace's root: Pinned, Recent, and its items, or what search or the tag filter finds.
struct BrowserScreen: View {
    let browser: WorkspaceBrowser
    let browsing: WorkspaceBrowsing
    let services: AppServices
    @State private var places: [BrowserPlace] = []
    @State private var action: FileAction?

    var body: some View {
        @Bindable var browser = browser
        NavigationStack(path: $places) {
            List {
                if browser.showsFolders {
                    folders
                } else if browser.searchQuery.isEmpty {
                    filtered
                } else {
                    searchResults
                }
            }
            .searchable(text: $browser.searchQuery, prompt: "Search")
            .navigationTitle(browser.name)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink(value: BrowserPlace.workspaces) {
                        Image(systemName: "square.stack")
                    }
                    .accessibilityLabel("Workspaces")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: BrowserPlace.tags) {
                        Image(systemName: browser.tagFilters.isEmpty ? "tag" : "tag.fill")
                    }
                    .accessibilityLabel(browser.tagFilters.isEmpty ? "Filter by Tag" : "Filtering by Tag")
                }
                if browser.showsFolders {
                    NewItemButtons(folder: "") { action = $0 }
                }
            }
            .fileActions($action, browser: browser) { places.append(.note($0)) }
            .navigationDestination(for: BrowserPlace.self) { place in
                destination(place)
            }
        }
        .onChange(of: browser.request, initial: true) {
            switch browser.takeRequest() {
            case .select(let path), .openAlone(let path):
                // A complication tapped over a sheet left up shows its note, as New Note shows its sheet in place.
                action = nil
                places = [.note(path)]
            case .newNote:
                places = []
                action = .newNote("")
            case .newICloudWorkspace, nil:
                break
            }
        }
    }

    @ViewBuilder
    private var folders: some View {
        if browser.rootUnreadable {
            Text("This workspace's folder can't be read.")
                .foregroundStyle(.secondary)
        }
        let pinned = browser.pinnedFiles()
        if !pinned.isEmpty {
            Section("Pinned") {
                ForEach(pinned) { NodeRow(browser: browser, node: $0) { action = $0 } }
            }
        }
        let recent = browser.recentFiles()
        if !recent.isEmpty {
            Section("Recent") {
                ForEach(recent) { NodeRow(browser: browser, node: $0) { action = $0 } }
            }
        }
        let items = browser.items(in: "")
        Section(pinned.isEmpty && recent.isEmpty ? "" : "Notes") {
            ForEach(items) { NodeRow(browser: browser, node: $0) { action = $0 } }
            if items.isEmpty, pinned.isEmpty, browser.isLoaded(""), !browser.rootUnreadable {
                Text("No notes yet.")
                    .foregroundStyle(.secondary)
            }
        }
        more
    }

    @ViewBuilder
    private var filtered: some View {
        let files = browser.filteredFiles()
        Section {
            ForEach(files) { NodeRow(browser: browser, node: $0) { action = $0 } }
            if !browser.hasReadTags {
                ProgressView()
            } else if files.isEmpty {
                Text("No notes carry every tag filtered by.")
                    .foregroundStyle(.secondary)
            }
        } header: {
            TagPillsFlow(tags: browser.tagFilters, title: "Filtered by")
                .textCase(nil)
        }
        more
    }

    private var more: some View {
        Section {
            NavigationLink(value: BrowserPlace.recentlyDeleted) {
                Label("Recently Deleted", systemImage: "trash")
            }
            NavigationLink(value: BrowserPlace.settings) {
                if services.iCloud.showsAttention {
                    Label("Settings", systemImage: "exclamationmark.icloud")
                        .foregroundStyle(.orange)
                        .accessibilityLabel("Settings, iCloud needs attention")
                } else {
                    Label("Settings", systemImage: "gear")
                }
            }
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        ForEach(browser.searchResults) { result in
            NavigationLink(value: BrowserPlace.note(result.path)) {
                NoteRowContent(
                    name: (result.path as NSString).lastPathComponent,
                    excerpt: result.matches.first?.preview,
                    tasks: .none,
                    tags: []
                )
            }
        }
        if browser.isSearching {
            ProgressView()
        } else if browser.searchResults.isEmpty {
            Text("No Results")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func destination(_ place: BrowserPlace) -> some View {
        switch place {
        case .folder(let path):
            FolderScreen(browser: browser, folder: path) { places.append(.note($0)) }
        case .note(let path):
            NoteScreen(browser: browser, path: path) { places.append(.note($0)) }
        case .tags:
            TagFilterScreen(browser: browser)
        case .workspaces:
            WorkspacesScreen(browsing: browsing, shown: browser.workspace)
        case .recentlyDeleted:
            RecentlyDeletedScreen(services: services)
        case .settings:
            SettingsScreen(iCloud: services.iCloud)
        case .notesPassword:
            NotesPasswordScreen(notes: services.notes)
        case .licenses:
            LicensesScreen()
        }
    }
}
