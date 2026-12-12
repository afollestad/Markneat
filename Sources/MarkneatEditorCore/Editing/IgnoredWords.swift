import Observation

/// The words Ignore Spelling ignored in one open file, which both of its views check by: the rendered view's blocks
/// (`BlockListView+Spelling.swift`) and source mode (`SourceTextView`), so a word ignored in one isn't marked in the
/// other. The app hands one to both of a file's controllers. It starts with the app's own name, which no dictionary
/// knows, and which the Welcome note uses from the first launch.
@MainActor
@Observable
public final class IgnoredWords {
    package var words = ["Markneat"]

    public init() {}
}
