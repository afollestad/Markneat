import MarkneatAppCore
import SwiftUI

/// Locks a note, once the account's notes are unlocked and the person agrees.
struct LockNoteSheet: View {
    let browser: WorkspaceBrowser
    let path: String
    @State private var question: Result<LockQuestion, any Error>?

    var body: some View {
        if !browser.services.notes.isUnlocked {
            NavigationStack {
                OwnNotesGate(notes: browser.services.notes, reason: "Unlock your notes to lock another.")
            }
        } else {
            let title = "Lock “\(NoteRowContent.title(of: (path as NSString).lastPathComponent))”?"
            switch question {
            case nil:
                ProgressView()
                    .task {
                        do {
                            question = .success(try await browser.lockQuestion(path))
                        } catch {
                            question = .failure(error)
                        }
                    }
            case .success(let asked):
                ConfirmSheet(message: title, detail: asked.detail, action: "Lock") {
                    SheetResult(await browser.lock(path, readableImages: asked.readableImages))
                }
            case .failure(let error):
                ConfirmSheet(message: title, detail: error.localizedDescription, action: nil) { .done }
            }
        }
    }
}

struct RemoveLockSheet: View {
    let browser: WorkspaceBrowser
    let path: String

    var body: some View {
        UnlockedNote(browser: browser, path: path, reason: "Unlock this note to remove its lock.") {
            await browser.isShut(path)
        } content: {
            ConfirmSheet(
                message: "Remove the lock on “\(NoteRowContent.title(of: (path as NSString).lastPathComponent))”?",
                detail: "It'll open without a password, here and on your other devices.",
                action: "Remove Lock"
            ) { SheetResult(await browser.removeLock(path)) }
        }
    }
}

/// Deletes an item, a locked note once it's unlocked, so the images only it shows go with it.
struct TrashSheet: View {
    let browser: WorkspaceBrowser
    let path: String
    /// Asked as it was first: deleting changes what the browser would ask, while the sheet is still up.
    @State private var question: TrashQuestion

    init(browser: WorkspaceBrowser, path: String) {
        self.browser = browser
        self.path = path
        _question = State(initialValue: browser.trashQuestion(path))
    }

    var body: some View {
        UnlockedNote(
            browser: browser, path: path, reason: "Unlock this note so the images only it shows go with it.", skip: "Delete Without Them"
        ) {
            await browser.leavesImages(trashing: path)
        } content: {
            ConfirmSheet(message: question.title, detail: question.message, action: question.action, role: .destructive) {
                SheetResult(await browser.moveToTrash(path))
            }
        }
    }
}

/// `content`, once the note at `path` is unlocked, if it's shut, or the person goes on without.
private struct UnlockedNote<Content: View>: View {
    let browser: WorkspaceBrowser
    let path: String
    let reason: String
    var skip: String?
    let isShut: () async -> Bool
    @ViewBuilder let content: Content
    /// `nil` until it's known.
    @State private var needsUnlock: Bool?

    var body: some View {
        Group {
            switch needsUnlock {
            case nil:
                ProgressView()
            case true:
                NotesUnlockForm(
                    title: "“\(NoteRowContent.title(of: (path as NSString).lastPathComponent))” Is Locked",
                    reason: reason,
                    note: browser.url(of: path),
                    skip: skip.map { title in NotesUnlockForm.Skip(title: title) { needsUnlock = false } },
                    unlocking: browser.notesUnlock(for: path)
                )
            case false:
                content
            }
        }
        .task(id: browser.services.notes.keyChanges) { needsUnlock = await isShut() }
    }
}

/// Asks before `act`, as sync's questions do (`QuestionContent`), and says why it was refused, or what it left undone.
struct ConfirmSheet: View {
    private let asked: WatchQuestion
    private let act: () async -> SheetResult
    @State private var answered: WatchQuestion?
    @State private var isActing = false
    @Environment(\.dismiss) private var dismiss

    /// With no `action`, there's only `detail` to read.
    init(message: String, detail: String, action: String?, role: ButtonRole? = nil, act: @escaping () async -> SheetResult) {
        let choices = action.map {
            [WatchQuestion.Choice(title: $0, role: role, answer: true), WatchQuestion.Choice(title: "Cancel", role: .cancel, answer: false)]
        } ?? [WatchQuestion.Choice(title: "OK", role: nil, answer: false)]
        asked = WatchQuestion(message: message, detail: detail, choices: choices) { _ in }
        self.act = act
    }

    var body: some View {
        ScrollView {
            QuestionContent(question: answered ?? asked) { confirmed in
                guard confirmed else {
                    dismiss()
                    return
                }
                Task {
                    isActing = true
                    let notice = await act().notice
                    isActing = false
                    guard let notice else {
                        dismiss()
                        return
                    }
                    answered = WatchQuestion(message: asked.message, detail: notice, choices: [.init(title: "OK", role: nil, answer: false)]) { _ in }
                    AccessibilityNotification.Announcement(notice).post()
                }
            }
            .disabled(isActing)
        }
        .interactiveDismissDisabled(isActing)
        .toolbarVisibility(.hidden, for: .navigationBar)
    }
}
