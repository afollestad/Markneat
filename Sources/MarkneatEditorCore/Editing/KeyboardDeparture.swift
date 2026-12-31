/// The keyboard having just left an editor's text, in this turn of the run loop: UIKit takes it from a view being removed,
/// before or after SwiftUI makes the one replacing it, which is to have it.
@MainActor
final class KeyboardDeparture {
    private(set) var isRecent = false
    /// The rendered view's caret or selection as it went.
    private(set) var place: CaretPlace?

    func note(at place: CaretPlace? = nil) {
        isRecent = true
        self.place = place
        Task {
            isRecent = false
            self.place = nil
        }
    }
}
