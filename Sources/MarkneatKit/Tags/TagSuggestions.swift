import Foundation

/// The tags offered as one is added to a note.
public enum TagSuggestions {
    public static let limit = 6

    /// Of `catalog`, in its order (most used first), those `typed` matches that `tags` lacks, `limit` at most.
    public static func matching(_ typed: String, in catalog: [String], excluding tags: [String]) -> [String] {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        let taken = Set(tags.map(FrontMatterFields.tagKey))
        var starting: [String] = []
        var containing: [String] = []
        for tag in catalog where !taken.contains(FrontMatterFields.tagKey(tag)) {
            if typed.isEmpty || tag.range(of: typed, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil {
                starting.append(tag)
                if starting.count == limit {
                    break
                }
            } else if tag.localizedStandardContains(typed) {
                containing.append(tag)
            }
        }
        return Array((starting + containing).prefix(limit))
    }
}
