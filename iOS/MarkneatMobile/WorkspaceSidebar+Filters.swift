import MarkneatEditorCore
import MarkneatUI
import SwiftUI

struct SidebarSearchField: ViewModifier {
    @Bindable var model: WorkspaceWindowModel
    @Binding var isPresented: Bool
    var isFocused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        if model.isFileAlone {
            content
        } else {
            content
                .searchable(text: $model.searchQuery, isPresented: $isPresented, prompt: "Search Workspace")
                .searchFocused(isFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

/// The Mac's tag filter button (`SidebarTagFilterButton`), in a toolbar's style.
struct TagFilterButton: View {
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
