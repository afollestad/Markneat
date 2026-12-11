import MarkneatKit
import MarkneatKitMac
import SwiftUI

/// The running version, whether a newer one exists, downloading and installing it, and the notes of what changed.
struct UpdatesSettingsPage: View {
    let model: SettingsModel

    var body: some View {
        let updates = model.updates.manager
        VStack(alignment: .leading, spacing: SettingsScreenLayout.settingsSectionSpacing) {
            SettingsFormSection("Markneat") {
                SettingsFormRow {
                    SettingsResponsiveControlRow("Version") {
                        HStack(spacing: 10) {
                            Spacer()
                            Text(updates.currentVersionString ?? "Unknown")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Button("Check Now") {
                                Task { await model.updates.check() }
                            }
                            .disabled(updates.isChecking)
                        }
                    }
                }
                SettingsFormRow {
                    SettingsResponsiveControlRow("Status") {
                        UpdateStatusView(updates: updates)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                if let action = UpdateAction(updates) {
                    SettingsFormRow {
                        UpdateActionView(action: action, updates: model.updates)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                SettingsToggleRow(
                    "Check for updates automatically",
                    helpText: "Markneat checks GitHub when it opens and every 6 hours.",
                    isOn: Binding(
                        get: { model.settings.checksForUpdatesAutomatically },
                        set: { model.setChecksForUpdatesAutomatically($0) }
                    ),
                    showsDivider: false
                )
            }
            if showsNotes(updates), !updates.releaseNotes.isEmpty {
                SettingsFormSection("What's New") {
                    ForEach(Array(updates.releaseNotes.enumerated()), id: \.element.tagName) { index, note in
                        SettingsFormRow(showsDivider: index < updates.releaseNotes.count - 1) {
                            UpdateReleaseNoteView(note: note)
                        }
                    }
                }
            }
        }
    }

    /// Notes describe what an update brings, so they show only while one is on offer or ready.
    private func showsNotes(_ updates: AppUpdateManager) -> Bool {
        if case .updateAvailable = updates.status {
            return true
        }
        return updates.stagedUpdate != nil
    }
}

private struct UpdateStatusView: View {
    let updates: AppUpdateManager

    var body: some View {
        if updates.isChecking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            }
        } else {
            switch updates.status {
            case .idle:
                Text("Not checked yet").foregroundStyle(.secondary)
            case .upToDate:
                upToDate.foregroundStyle(.secondary)
            case .updateAvailable(let release, _):
                Label("Version \(release.version.description) is available", systemImage: "arrow.down.circle.fill")
                    .foregroundStyle(.green)
            case .unavailable(let reason):
                Label(reason.message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    /// A `Text` date style, so the time follows the environment's time zone and locale.
    private var upToDate: Text {
        guard let date = updates.lastCheckedAt else {
            return Text("Up to date")
        }
        return Text("Up to date · checked \(Text(date, style: .time))")
    }
}

/// What the action row offers, from the download state and the last check.
enum UpdateAction: Equatable {
    case download(version: String)
    /// Only a download in flight can stop: a check is brief, and staging and installing must finish once begun.
    case progress(String, fraction: Double?, cancellable: Bool)
    case install(version: String)
    case failed(String)
    /// An update is out, but can't be installed here: this build only checks, or this copy can't be replaced where it
    /// is.
    case cannotInstall(String)

    init?(_ updates: AppUpdateManager) {
        switch updates.downloadState {
        case .checkingLatestRelease:
            self = .progress("Checking…", fraction: nil, cancellable: false)
        case .downloading(let release, let progress):
            self = .progress("Downloading \(release.version.description)…", fraction: progress, cancellable: true)
        case .staging(let release):
            self = .progress("Verifying \(release.version.description)…", fraction: nil, cancellable: false)
        case .readyToInstall(let staged):
            self = .install(version: staged.release.version.description)
        case .installing:
            self = .progress("Installing…", fraction: nil, cancellable: false)
        case .failed(let failure):
            self = .failed(failure.message)
        case .idle:
            guard case .updateAvailable(let release, _) = updates.status else {
                return nil
            }
            if !updates.canInstall {
                self = .cannotInstall("Development builds check for updates but don't install them.")
            } else if let problem = updates.installLocationProblem {
                self = .cannotInstall(problem)
            } else {
                self = .download(version: release.version.description)
            }
        }
    }
}

private struct UpdateActionView: View {
    let action: UpdateAction
    let updates: UpdatesModel

    var body: some View {
        switch action {
        case .download(let version):
            Button("Download \(version)") {
                Task { await updates.download() }
            }
            .buttonStyle(.borderedProminent)
        case .progress(let label, let fraction, let cancellable):
            HStack(spacing: 10) {
                Text(label).foregroundStyle(.secondary)
                if let fraction {
                    ProgressView(value: fraction)
                        .frame(width: 140)
                        .accessibilityLabel("Download progress")
                } else {
                    ProgressView().controlSize(.small)
                }
                if cancellable {
                    Button("Cancel") { updates.cancelDownload() }
                }
            }
        case .install(let version):
            HStack(spacing: 10) {
                Text("Version \(version) is ready.").foregroundStyle(.secondary)
                Button("Install & Relaunch") {
                    Task { await updates.install() }
                }
                .buttonStyle(.borderedProminent)
            }
        case .failed(let message):
            VStack(alignment: .trailing, spacing: 6) {
                SettingsErrorLabel(message)
                Button("Try Again") {
                    Task { await updates.retry() }
                }
            }
        case .cannotInstall(let reason):
            Text(reason)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct UpdateReleaseNoteView: View {
    let note: AppUpdateReleaseNote

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(note.tagName).font(.headline)
            Text(Self.rendered(note.changelogMarkdown))
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Inline Markdown with line breaks kept, so a list or headings still read as lines; full block rendering is more
    /// than release notes need.
    static func rendered(_ markdown: String) -> AttributedString {
        let text = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return AttributedString("No notes for this release.")
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
