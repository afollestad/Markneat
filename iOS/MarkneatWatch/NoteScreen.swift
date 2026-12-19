import MarkneatAppCore
import SwiftUI

/// A note's Markdown as written, until the watch renders notes.
struct NoteScreen: View {
    let browser: WorkspaceBrowser
    let path: String
    @State private var text: String?
    @State private var isUnreadable = false

    var body: some View {
        ScrollView {
            if let text {
                Text(text)
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if isUnreadable {
                Text("This note can't be read.")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(NoteRowContent.title(of: (path as NSString).lastPathComponent))
        .task(id: path) {
            browser.open(path)
            text = await Self.read(browser.root?.appendingPathComponent(path))
            isUnreadable = text == nil
        }
        .onDisappear { browser.closeOpenNote() }
    }

    /// One `Text` lays out all it holds at once.
    private nonisolated static let shownBytes = 32_768

    @concurrent
    private static func read(_ url: URL?) async -> String? {
        guard let url, let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: shownBytes + 1) ?? Data() else {
            return nil
        }
        // The cut may fall inside a character, whose up to three leading bytes go.
        let head = data.prefix(shownBytes)
        guard let text = (0...3).lazy.compactMap({ String(bytes: head.dropLast($0), encoding: .utf8) }).first else {
            return nil
        }
        return data.count > shownBytes ? text + "\n…" : text
    }
}
