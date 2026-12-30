import SwiftUI

extension View {
    /// Scrolls a sidebar's list to the row being renamed: it makes no field for one out of sight, so typing would go
    /// elsewhere.
    package func scrollsToRenamedRow(_ model: WorkspaceWindowModel) -> some View {
        modifier(RenamedRowScroller(model: model))
    }
}

private struct RenamedRowScroller: ViewModifier {
    let model: WorkspaceWindowModel

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onChange(of: model.renaming, initial: true) { _, path in
                    if let path {
                        proxy.scrollTo(path)
                    }
                }
        }
    }
}
