import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// The open file, or what stands in for it: nothing open, a file another window has, or one still loading or unable to
/// open. Each app passes its own source and rendered editors for a session's file.
package struct FilePane<Source: View, Rendered: View>: View {
    let model: WorkspaceWindowModel
    @ViewBuilder let source: (DocumentSession, OpenDocument) -> Source
    @ViewBuilder let rendered: (DocumentSession, OpenDocument) -> Rendered

    package init(
        model: WorkspaceWindowModel,
        @ViewBuilder source: @escaping (DocumentSession, OpenDocument) -> Source,
        @ViewBuilder rendered: @escaping (DocumentSession, OpenDocument) -> Rendered
    ) {
        self.model = model
        self.source = source
        self.rendered = rendered
    }

    package var body: some View {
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
                SessionPane(session: session, document: document, model: model, source: source, rendered: rendered)
            }
        } else if model.root == nil, model.isFileAlone {
            PlaceholderPane { FileNotFound(model: model, isPane: true) }
        } else {
            PlaceholderPane {
                EmptyState(systemImage: "doc.text", title: "No File Open", message: "Choose a file in the sidebar, or make a new one.", size: .pane) {
                    Button(MenuCommand.newFile.title) { Task { await model.newFile() } }
                        .disabled(!model.reachesFolder)
                }
            }
        }
    }
}

private struct SessionPane<Source: View, Rendered: View>: View {
    let session: DocumentSession
    let document: OpenDocument
    let model: WorkspaceWindowModel
    let source: (DocumentSession, OpenDocument) -> Source
    let rendered: (DocumentSession, OpenDocument) -> Rendered

    var body: some View {
        if case .failed(let failure) = session.phase {
            PlaceholderPane {
                switch failure {
                case .binary:
                    EmptyState(systemImage: Self.failedImage, title: Self.failedTitle, message: "It holds binary data, not text.", size: .pane)
                case .unreadable(let reason):
                    EmptyState(systemImage: Self.failedImage, title: Self.failedTitle, message: reason, size: .pane) {
                        Button("Try Again") { Task { await model.retryOpening() } }
                    }
                }
            }
        } else if session.phase == .locked, session.isDeleted {
            PlaceholderPane {
                // No Restore: the session holds none of its text to write back.
                EmptyState(
                    systemImage: "trash",
                    title: "This Note Is Gone",
                    message: "It was deleted or moved to \(PlatformWords.trash).",
                    size: .pane
                ) {
                    Button("Close") { Task { await model.closeDeletedFile() } }
                }
            }
        } else if session.isShut {
            PlaceholderPane {
                LockedNoteGate(session: session, model: model)
                    // Another note's keeps nothing typed for this one.
                    .id(ObjectIdentifier(session))
            }
        } else if session.phase == .ready || (session.phase == .loading && session.preview != nil) {
            // One branch for a large file's start while the rest parses and for the whole file, so the rendered view
            // stays the same view, keeping its place, as one becomes the other.
            VStack(spacing: 0) {
                DocumentBanners(session: session, model: model)
                if model.showsSource {
                    if session.phase == .ready {
                        source(session, document)
                    } else {
                        // Source mode shows the file's text, which comes with the whole document.
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    rendered(session, document)
                        // A view per file: each session counts its own generations, so two files' counts can match.
                        .id(ObjectIdentifier(document))
                }
                DocumentStatusBar(model: model, document: document, session: session, showsSource: model.showsSource)
                    .hiddenWhileTyping(model.keyboardIsTaken)
            }
            .runsUnderKeyboard()
        } else {
            PlaceholderPane {
                ProgressView()
                    .controlSize(.small)
            }
        }
    }

    private static var failedImage: String { "exclamationmark.triangle" }
    private static var failedTitle: String { "Can't Open This File" }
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
