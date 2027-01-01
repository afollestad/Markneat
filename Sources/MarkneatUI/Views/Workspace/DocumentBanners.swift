import MarkneatAppCore
import MarkneatKit
import SwiftUI

/// What's wrong with the open file, most urgent first, each with what can be done about it.
package struct DocumentBanners: View {
    let session: DocumentSession
    let model: WorkspaceWindowModel

    package init(session: DocumentSession, model: WorkspaceWindowModel) {
        self.session = session
        self.model = model
    }

    package var body: some View {
        VStack(spacing: 0) {
            if session.hasConflict {
                DocumentBanner(
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .orange,
                    message: "This file changed on disk while you were editing it."
                ) {
                    Button("Keep My Version") { Task { await model.keepMyVersion() } }
                    Button("Use Version on Disk") { Task { await model.useVersionOnDisk() } }
                }
            }
            if session.isDeleted {
                DocumentBanner(systemImage: "trash", tint: .red, message: "This file was deleted or moved to \(PlatformWords.trash).") {
                    Button("Restore") { Task { await model.restoreDeletedFile() } }
                    Button("Close") { Task { await model.closeDeletedFile() } }
                }
            }
            if let failure = session.saveFailure {
                DocumentBanner(systemImage: "exclamationmark.triangle", tint: .red, message: "Couldn't save: \(failure)") {
                    Button("Try Again") { Task { await model.retrySaving() } }
                }
            }
            if session.versionFailure != nil, model.isFileAlone {
                DocumentBanner(
                    systemImage: "exclamationmark.triangle",
                    tint: .red,
                    message: "This note has another version. Open its folder in Markneat to keep both."
                ) {
                    EmptyView()
                }
            } else if let failure = session.versionFailure {
                DocumentBanner(
                    systemImage: "exclamationmark.triangle",
                    tint: .red,
                    message: Self.message(forUnsavedVersion: failure)
                ) {
                    Button("Try Again") { model.retryKeepingOtherVersions() }
                }
            }
            if !session.keptCopies.isEmpty {
                DocumentBanner(systemImage: "doc.on.doc", tint: .orange, message: Self.message(forCopies: session.keptCopies.count)) {
                    Button("Show Copy") { model.showKeptCopy() }
                    Button("Dismiss") { model.dismissKeptCopies() }
                }
            }
            if let reason = session.readOnlyReason {
                DocumentBanner(systemImage: "lock", tint: .secondary, message: message(for: reason)) {
                    EmptyView()
                }
            } else if let lock = session.shareLock {
                let message = "Read-only: " + lock.message(startingSentence: false)
                DocumentBanner(systemImage: "lock", tint: .secondary, message: message) {
                    EmptyView()
                }
            }
            if model.document?.blocksRemoteImages == true, !model.showsSource, !model.allowsRemoteImages {
                DocumentBanner(
                    systemImage: "photo",
                    tint: .secondary,
                    message: "Images from the web are hidden: loading one tells its site you opened this file."
                ) {
                    Button("Load Images") { model.allowRemoteImages() }
                }
            }
        }
    }

    /// Not "another device's": the version set aside can be this one's.
    package static func message(forCopies count: Int) -> String {
        count == 1 ? "Another version of this note was saved beside it." : "Other versions of this note were saved beside it."
    }

    package static func message(forUnsavedVersion failure: String) -> String {
        "Couldn't save another version of this note: \(failure)"
    }

    private func message(for reason: ReadOnlyReason) -> String {
        switch reason {
        case .notWritable:
            "Read-only: you don't have permission to change this file."
        case .undecodable:
            "Read-only: this file isn't valid text in any encoding Markneat reads, and saving could damage it."
        }
    }
}

/// A message about the open file, across the top of the editor.
struct DocumentBanner<Actions: View>: View {
    let systemImage: String
    let tint: Color
    let message: String
    @ViewBuilder let actions: Actions

    init(systemImage: String, tint: Color, message: String, @ViewBuilder actions: () -> Actions) {
        self.systemImage = systemImage
        self.tint = tint
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                    // One width for every glyph, so every banner's message starts in the same place.
                    .frame(width: 18)
                    .accessibilityHidden(true)
                // An iPhone rarely has room for both on one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        text.lineLimit(1)
                        buttons
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        text.lineLimit(4)
                        if Actions.self != EmptyView.self {
                            buttons
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()
                // As `BottomBar`'s does.
                .ignoresSafeArea(edges: .horizontal)
        }
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var text: some View {
        Text(message)
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            actions
        }
        // iOS draws a plain button as bare text, so two of them read as one.
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
