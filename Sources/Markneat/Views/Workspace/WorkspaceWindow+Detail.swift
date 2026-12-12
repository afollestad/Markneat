import MarkneatEditor
import MarkneatEditorCore
import MarkneatKit
import MarkneatUI
import SwiftUI

/// The open file, or what stands in for it: nothing open, a file another window has, or one still loading or unable to
/// open.
struct DocumentPane: View {
    let model: WorkspaceWindowModel

    var body: some View {
        if let document = model.document {
            switch document.content {
            case .elsewhere:
                PlaceholderPane {
                    EmptyState(
                        systemImage: "macwindow.on.rectangle",
                        title: "Open in Another Window",
                        message: "Another window is showing this file.",
                        size: .pane
                    ) {
                        Button("Show") { model.showOwningWindow() }
                    }
                }
            case .session(let session):
                SessionPane(session: session, document: document, model: model)
            }
        } else {
            PlaceholderPane {
                EmptyState(systemImage: "doc.text", title: "No File Open", message: "Choose a file in the sidebar, or make a new one.", size: .pane) {
                    Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
                        .disabled(model.root == nil)
                }
            }
        }
    }
}

private struct SessionPane: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    @Environment(\.appAccent) private var accent

    var body: some View {
        if case .failed(let failure) = session.phase {
            PlaceholderPane {
                EmptyState(systemImage: "exclamationmark.triangle", title: "Can't Open This File", message: message(for: failure), size: .pane)
            }
        } else if session.phase == .ready || (session.phase == .loading && session.preview != nil) {
            // One branch for a large file's start while the rest parses and for the whole file, so the rendered view
            // stays the same view, keeping its place, as one becomes the other.
            let isReady = session.phase == .ready
            let settings = model.editorSettings
            VStack(spacing: 0) {
                DocumentBanners(session: session, model: model)
                if model.showsSource {
                    if isReady {
                        SourceEditorView(
                            controller: document.editor,
                            isEditable: session.isEditable,
                            imageDirectory: session.url.deletingLastPathComponent(),
                            fontSize: settings.textSize,
                            checksSpelling: settings.checksSpelling,
                            checksGrammar: settings.checksGrammar,
                            theme: SourceTheme(accent: accent)
                        )
                    } else {
                        // Source mode shows the file's text, which comes with the whole document.
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    RenderedPane(
                        session: session,
                        theme: model.editorTheme(accent: accent),
                        allowsRemoteImages: model.allowsRemoteImages,
                        checksSpelling: settings.checksSpelling,
                        checksGrammar: settings.checksGrammar,
                        controller: document.renderedEditor
                    )
                    // A view per file: each session counts its own generations, so two files' counts can match.
                    .id(ObjectIdentifier(document))
                }
                DocumentStatusBar(model: model, document: document, session: session, showsSource: model.showsSource)
            }
        } else {
            PlaceholderPane {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private func message(for failure: DocumentLoadFailure) -> String {
        switch failure {
        case .binary:
            "It holds binary data, not text."
        case .unreadable(let reason):
            reason
        }
    }
}

/// The rendered view of the session's document. It reads the document itself, so each commit, which changes it, runs only
/// this body, not `SessionPane`'s, which builds the theme (font matching for a named family). It reads whether the file
/// is whole here too: this body can run before `SessionPane`'s once a large file's rest has parsed, and with the parent's
/// stale answer it passed the gone preview (`nil`) as the document, taking the generation the whole file then needed.
private struct RenderedPane: View {
    let session: DocumentSession
    let theme: EditorTheme
    let allowsRemoteImages: Bool
    let checksSpelling: Bool
    let checksGrammar: Bool
    let controller: EditorController

    var body: some View {
        let isReady = session.phase == .ready
        MarkdownEditorView(
            document: isReady ? session.document : session.preview?.document,
            generation: session.contentGeneration,
            wholeFileBytes: isReady ? nil : session.preview?.fileBytes,
            theme: theme,
            isEditable: session.isEditable,
            imageDirectory: session.url.deletingLastPathComponent(),
            allowsRemoteImages: allowsRemoteImages,
            checksSpelling: checksSpelling,
            checksGrammar: checksGrammar,
            rereadGeneration: session.rereadGeneration,
            controller: controller
        )
    }
}

/// What stands in for a file's contents, over an empty bottom bar: the sidebar footer's divider carries on across the
/// window whether or not a file shows, where a pane with no bar stopped it at the sidebar's edge.
private struct PlaceholderPane<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomBar {}
        }
    }
}
