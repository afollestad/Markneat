import Foundation
import MarkneatKit

extension WorkspaceViewState {
    /// The Pinned section's order, of paths relative to the root: by name as Finder sorts, then by folder.
    package static func pinnedOrder(_ lhs: String, _ rhs: String) -> Bool {
        switch (lhs as NSString).lastPathComponent.localizedStandardCompare((rhs as NSString).lastPathComponent) {
        case .orderedSame: lhs.localizedStandardCompare(rhs) == .orderedAscending
        case let order: order == .orderedAscending
        }
    }
}
